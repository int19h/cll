#!/usr/bin/env ruby
# Check direct action pins, least permissions, and preview/partial-output wiring.
require 'yaml'
root = File.expand_path('..', __dir__)
path = ARGV[0] || File.join(root, '.github/workflows/build.yml')
text = File.read(path)
workflow = YAML.safe_load(text)
errors = []
check = ->(condition, message) { errors << message unless condition }
check.call(workflow['permissions'] == {}, 'Top-level permissions must be empty.')
expected = {
  'build' => { 'contents' => 'read', 'actions' => 'read', 'pages' => 'read' },
  'deploy' => { 'contents' => 'read', 'pages' => 'write', 'id-token' => 'write' }
}
expected.each do |name, permissions|
  job = workflow.fetch('jobs').fetch(name)
  check.call(job['permissions'] == permissions, "#{name} has the wrong permissions.")
  check.call(job['timeout-minutes'].is_a?(Integer) && job['timeout-minutes'] > 0, "#{name} needs a timeout.")
  job.fetch('steps').each do |step|
    reference = step['uses']
    next if reference.nil?
    check.call(reference.match?(/\A[^@]+@[0-9a-f]{40}\z/), "#{name} uses an unpinned action: #{reference}")
    if reference.start_with?('actions/upload-', 'actions/deploy-pages@')
      line = text.lines.find { |candidate| candidate.include?(reference) }
      check.call(line&.match?(/# v[0-9]+\.[0-9]+\.[0-9]+\s*$/), "#{reference} needs a release-version comment.")
    end
    if reference.start_with?('actions/upload-')
      check.call(step.fetch('with')['retention-days'] == 14, "#{step['name']} needs 14-day retention.")
    end
  end
end
jobs = workflow.fetch('jobs')
build = jobs.fetch('build')
deploy = jobs.fetch('deploy')
steps = build.fetch('steps')
guard = steps.find { |s| s['id'] == 'guard' }
check.call(guard && guard.fetch('env')['GH_TOKEN'] == '${{ github.token }}', 'Early guard must receive the job token.')
check.call(build.fetch('outputs')['preview'] == '${{ steps.branch_rules.outputs.preview }}', 'Build must export the environment eligibility result.')
check.call(steps.index(guard) < steps.index(steps.find { |s| s['id'] == 'ready' }), 'Early guard must run before building.')
rules = steps.find { |s| s['id'] == 'branch_rules' }
check.call(rules && rules['if'] == "steps.guard.outputs.preview == 'true'" && rules.fetch('env')['GH_TOKEN'] == '${{ github.token }}', 'Environment check must require the release guard and job token.')
check.call(rules['run'] == 'python3 scripts/check-preview-branch-rules.py' && steps.index(guard) < steps.index(rules) && steps.index(rules) < steps.index(steps.find { |s| s['id'] == 'ready' }), 'Environment rules must be checked before building.')
check.call(deploy['needs'] == 'build' && deploy['if'] == "needs.build.outputs.preview == 'true'", 'Deployment must require the guarded successful build.')
check.call(deploy.fetch('concurrency') == {'group' => 'book-pages-preview', 'cancel-in-progress' => false}, 'Preview must serialize without joining the release concurrency group.')
check.call(deploy.fetch('environment')['name'] == 'github-pages', 'Deployment must use the protected environment.')
late, action, link = deploy.fetch('steps')
check.call(deploy['steps'].length == 3 && late['id'] == 'late_guard', 'Inline late guard must immediately precede deployment.')
check.call(late.fetch('env')['GH_TOKEN'] == '${{ github.token }}', 'Late guard must receive the job token.')
check.call(late['run'].include?('urllib.request') && !late['run'].include?('bash scripts/'), 'Late guard must use inline API code, never branch scripts.')
check.call(action['uses'].start_with?('actions/deploy-pages@') && action['if'] == "steps.late_guard.outputs.deploy == 'true'", 'Deploy action must require the late guard.')
check.call(link['if'] == "steps.deployment.outcome == 'success'", 'Only a successful deployment can produce a preview link.')
check.call(deploy['steps'].none? { |s| s['uses']&.start_with?('actions/checkout@') }, 'Deployment must not check out branch code.')
upload = steps.find { |s| s['name'] == 'Upload Pages preview' }
worktree_guard = steps.find { |s| s['name'] == 'Check worktree wrote nothing outside build' }
check.call(workflow.dig('env', 'PYTHONDONTWRITEBYTECODE') == '1', 'Build workflow must disable Python bytecode writes.')
check.call(worktree_guard && worktree_guard['if'] == "${{ !cancelled() && steps.ready.outcome == 'success' }}" && worktree_guard['run'] == 'python3 scripts/test-single-output-folder.py --check-worktree' && steps.index(worktree_guard) < steps.index(upload), 'Build workflow must check the worktree before uploading a Pages preview.')
check.call(upload['if'] == "${{ success() && steps.guard.outputs.preview == 'true' && steps.branch_rules.outputs.preview == 'true' && steps.build_html.outcome == 'success' }}", 'Pages upload must require the early guard and successful HTML/job.')
%w[html epub pdf pdf-weasyprint pdf-typst pdf-context].each do |fmt|
  id = 'build_' + fmt.tr('-', '_')
  step = steps.find { |s| s['id'] == id }
  check.call(step && step['continue-on-error'] == true, "#{fmt} failure must not discard other formats.")
  check.call(step['if'] == "${{ !cancelled() && steps.ready.outcome == 'success' && contains(format(' {0} ', steps.formats.outputs.list), ' #{fmt} ') }}", "#{fmt} must require successful prerequisites and exact selection.")
  artifact = steps.find { |s| s['name'] == "Upload #{fmt}" }
  check.call(artifact['if'] == "${{ !cancelled() && steps.#{id}.outcome == 'success' }}", "#{fmt} upload must survive another format's failure.")
end
prince = steps.find { |s| s['name'] == 'Install Prince (PDF renderer)' }['run']
sha = File.read(File.join(root, 'Dockerfile'))[/amd64\) prince_sha256=([0-9a-f]{64})/, 1]
check.call(sha && prince.include?(sha + '  prince_16.2-1_ubuntu26.04_amd64.deb') && prince.index('sha256sum -c -') < prince.index('sudo apt-get install'), 'Prince must match the Dockerfile hash before installation.')
base = File.read(File.join(root, 'Dockerfile'))[/^FROM ubuntu:(\d+\.\d+)@/, 1]
check.call(base, 'Dockerfile must pin an ubuntu:NN.NN base image.')
collect = ->(node, releases) do
  case node
  when String
    node.scan(/ubuntu-(\d+\.\d+)/) { |release| releases << release[0] }
  when Array
    node.each { |entry| collect.call(entry, releases) }
  when Hash
    node.each_value { |entry| collect.call(entry, releases) }
  end
end
labels = {}
{'build' => path, 'checks' => File.join(root, '.github/workflows/checks.yml')}.each do |file_name, file_path|
  YAML.safe_load(File.read(file_path)).fetch('jobs').each do |job, body|
    runners = body['runs-on']
    runners = [runners] unless runners.is_a?(Array)
    runners.each do |runner|
      found = []
      if runner.is_a?(Hash)
        collect.call(runner['labels'], found)
      else
        collect.call(runner, found)
      end
      (labels["#{file_name}.#{job}"] ||= []).concat(found)
    end
    refs = []
    collect_refs = ->(node) do
      case node
      when String
        node.scan(/matrix\.([A-Za-z_][A-Za-z0-9_-]*)/) { |field| refs << field[0] }
        node.scan(/matrix\[\s*['"]([A-Za-z_][A-Za-z0-9_-]*)['"]\s*\]/) { |field| refs << field[0] }
      when Array
        node.each { |entry| collect_refs.call(entry) }
      when Hash
        node.each_value { |entry| collect_refs.call(entry) }
      end
    end
    # Only labels pin the runner OS: a mapping's group names its runner
    # group, so a matrix reference there must not count as a runner.
    runners.each do |runner|
      collect_refs.call(runner.is_a?(Hash) ? runner['labels'] : runner)
    end
    strategy = body['strategy']
    if strategy.is_a?(Hash) && strategy['matrix'].is_a?(Hash)
      matrix = strategy['matrix']
      refs.uniq.each do |field|
        found = []
        # GitHub expands the base matrix first: exclude removes whole
        # values, include adds entries back afterwards, and only then do
        # the resulting labels pick runners.
        values = matrix.key?(field) ? Array(matrix[field]) : []
        excludes = matrix['exclude']
        if excludes.nil?
          # No removed values.
        elsif excludes.is_a?(Array)
          excludes.each do |entry|
            # Only an entry naming just this field provably removes every
            # run with the value; a conditional entry may leave some runs.
            next unless entry.is_a?(Hash) && entry.keys == [field]
            values.reject! { |value| value == entry[field] }
          end
        else
          errors << "#{file_name} #{job}: strategy.matrix.exclude is built at run time; the guard cannot resolve it."
        end
        includes = matrix['include']
        if includes.nil?
          # No extra values.
        elsif includes.is_a?(Array)
          includes.each do |entry|
            values << entry[field] if entry.is_a?(Hash) && entry.key?(field)
          end
        else
          errors << "#{file_name} #{job}: strategy.matrix.include is built at run time; the guard cannot resolve it."
        end
        values.each { |value| collect.call(value, found) }
        (labels["#{file_name}.#{job} (matrix:#{field})"] ||= []).concat(found)
      end
    end
    mentions_matrix = false
    scan_matrix = ->(node) do
      case node
      when String
        mentions_matrix = true if node.match?(/matrix[\.\[]/)
      when Array
        node.each { |entry| scan_matrix.call(entry) }
      when Hash
        node.each_value { |entry| scan_matrix.call(entry) }
      end
    end
    scan_matrix.call(runners)
    if mentions_matrix
      prefix = "#{file_name}.#{job}"
      total = []
      labels.each do |key, releases|
        total.concat(releases) if key == prefix || key.start_with?(prefix + ' (matrix:')
      end
      errors << "#{file_name} #{job}: runs-on mentions matrix but no Ubuntu release was found for it." if total.empty?
    end
  end
end
labels.reject! { |_job, releases| releases.empty? }
check.call(labels.any?, 'No pinned Ubuntu runner found.')
mismatched = labels.reject { |_job, releases| releases.uniq == [base] }
check.call(mismatched.empty?, "Pinned runners must match the Dockerfile base ubuntu-#{base}: #{mismatched}.")
rubies = []
YAML.safe_load(File.read(File.join(root, '.github/workflows/checks.yml'))).fetch('jobs').each_value do |body|
  (body['steps'] || []).each do |step|
    version = step.dig('with', 'ruby-version')
    rubies << version if version
  end
end
check.call(rubies.any?, 'No pinned Ruby found.')
check.call(rubies.uniq == ['3.3'], "Pinned Rubies must all match: #{rubies}.")
abort errors.join("\n") unless errors.empty?
puts 'Build workflow: direct pins, permissions, retention, timeouts, and guard/partial-output wiring pass.'

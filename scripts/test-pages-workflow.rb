#!/usr/bin/env ruby
# Check the Pages workflow's direct action pins and token permissions.
require 'yaml'

path = File.expand_path('../.github/workflows/pages.yml', __dir__)
text = File.read(path)
workflow = YAML.safe_load(text)
errors = []
errors << 'Top-level permissions must be empty.' unless workflow['permissions'] == {}
expected = {
  'build' => { 'contents' => 'write', 'pages' => 'read' },
  'deploy' => { 'pages' => 'write', 'id-token' => 'write' }
}
expected.each do |name, permissions|
  job = workflow.fetch('jobs').fetch(name)
  errors << "#{name} has the wrong permissions." unless job['permissions'] == permissions
  job.fetch('steps').each do |step|
    reference = step['uses']
    next if reference.nil? || reference.start_with?('./')
    unless reference.match?(/\A[^@]+@[0-9a-f]{40}\z/)
      errors << "#{name} uses an unpinned action: #{reference}"
    end
    if reference.start_with?('actions/upload-pages-artifact@', 'actions/deploy-pages@')
      line = text.lines.find { |candidate| candidate.include?(reference) }
      unless line&.match?(/# v[0-9]+\.[0-9]+\.[0-9]+\s*$/)
        errors << "#{reference} needs a release-version comment."
      end
    end
  end
end
# The cache keys (scripts/build-versions.sh) name the Ubuntu release and the
# pinned tools, so a change of either rebuilds what it affects (issues #312
# and #612). They must match the workflow that produces the cached files.
build_versions = File.read(File.expand_path('../scripts/build-versions.sh', __dir__))
toolchain = build_versions[/^toolchain="(ubuntu-\d+\.\d+)"$/, 1]
errors << 'build-versions.sh must pin a toolchain="ubuntu-NN.NN" cache field.' if toolchain.nil?

def setup_node(workflow)
  workflow.fetch('jobs').fetch('build').fetch('steps').select { |step| step['uses'].to_s.start_with?('actions/setup-node@') }
end

def pin_errors(workflow, build_versions)
  steps = workflow.fetch('jobs').fetch('build').fetch('steps')
  scripts = steps.map { |step| step['run'].to_s.lines.map { |line| line.sub(/(^|\s)#.*$/, '') }.join }.join("\n")
  gems = scripts.scan(/\bgem install\b(.*)/).flat_map { |line| line.first.split.reject { |word| word.start_with?('-') } }
  npm = scripts.scan(/\bnpm install -g\b(.*)/).flat_map { |line| line.first.split }
  # Each setup step must name its version. One without it gives "node:".
  node = setup_node(workflow).map { |step| "node:#{(step['with'] || {})['node-version']}" }.uniq
  { 'toolchain_pins' => gems + npm + node,
    'book_pins' => scripts.scan(/\bprince_[\w.-]+\.deb\b/).uniq }.filter_map do |name, pins|
    recorded = build_versions[/^#{name}="(.*)"$/, 1]
    next if recorded == pins.join(' ')

    "#{name} in build-versions.sh is #{recorded.inspect}, but pages.yml installs #{pins.join(' ').inspect}. Change them together."
  end
end
found_pins = pin_errors(workflow, build_versions)
errors.concat(found_pins)
if found_pins.empty?
  # Each pin that changes in one place only must fail the rule. The same
  # change in both files must pass.
  build_versions.scan(/^(?:toolchain|book)_pins="(.*)"$/).flat_map { |line| line.first.split }.each do |pin|
    new_pin = pin.sub(/\d/) { |digit| ((digit.to_i + 1) % 10).to_s }
    old, new = [pin, new_pin].map { |value| value.sub(/\Anode:(.*)/, "node-version: '\\1'") }
    errors << "The pin rule misses a change of #{pin}." if pin_errors(YAML.safe_load(text.sub(old, new)), build_versions).empty?
    both = pin_errors(YAML.safe_load(text.gsub(old, new)), build_versions.sub(pin, new_pin))
    errors << "The pin rule refuses a correct change of #{pin}: #{both.join(' ')}" unless both.empty?
  end
  setup_node(workflow).each_index do |index|
    mutated = Marshal.load(Marshal.dump(workflow))
    setup_node(mutated)[index]['with'] = { 'node-version-file' => '.node-version' }
    errors << "The pin rule misses setup-node step #{index + 1} without node-version." if pin_errors(mutated, build_versions).empty?
  end
end
markdown_path = File.expand_path('../.github/workflows/markdown-edition.yml', __dir__)
{
  'pages.yml' => path,
  'site-tools.yml' => File.expand_path('../.github/workflows/site-tools.yml', __dir__),
  'markdown-edition.yml' => markdown_path
}.each do |name, workflow_path|
  YAML.safe_load(File.read(workflow_path)).fetch('jobs').each do |job, body|
    errors << "#{name} #{job} must run on #{toolchain}." unless body['runs-on'] == toolchain
  end
end

# Draft EPUBs need the validator, the cover renderer and its font check.
epub_tools = workflow.fetch('jobs').fetch('build').fetch('steps').find do |step|
  step['name'] == 'Install EPUB cover and validation tools'
end
unless epub_tools && epub_tools['if'] == "steps.formats.outputs.java == 'true'" &&
       (%w[default-jre-headless librsvg2-bin fontconfig] - epub_tools.fetch('run', '').split).empty?
  errors << 'Pages EPUB builds must install Java, librsvg2-bin and fontconfig.'
end

# Prince must be the Ubuntu 26.04 build, hash-checked before install.
# The hash is the amd64 one from Dockerfile on main (issue #312).
prince = workflow.fetch('jobs').fetch('build').fetch('steps').find { |step| step['name'] == 'Install Prince (PDF renderer)' }
prince_run = prince && prince['run']
prince_deb = 'prince_16.2-1_ubuntu26.04_amd64.deb'
prince_sha = '40b31c21895956a277c2849b7609a377c5fae5c3554c8c0a712e71535633fd68'
if prince_run.nil?
  errors << 'pages.yml needs an Install Prince (PDF renderer) step.'
else
  errors << 'Prince must install the Ubuntu 26.04 build.' unless prince_run.include?(prince_deb) && !prince_run.include?('ubuntu24.04')
  errors << 'Prince must pin the SHA-256 from Dockerfile on main.' unless prince_run.include?("#{prince_sha}  #{prince_deb}")
  check_at = prince_run.index('sha256sum -c -')
  install_at = prince_run.index('apt-get install')
  errors << 'Prince hash must be checked before install.' if check_at.nil? || install_at.nil? || check_at > install_at
end
# The deploy runs only code from the pages branch, also on old releases
# (issue #486). A later change on main must not reach it, for example
# through the width checker. So no step of pages.yml may read another tree
# with git, name main in a script or an action input, or set the width
# checker, and a checkout at the workspace root must take pages. The one
# place that names the checker is the build step's env, and it must name
# the pages copy. Shell comments do not count. This keeps a reasonable
# edit from undoing the rule by accident; it is not meant to resist a
# deliberate bypass.
CHECKER = '${{ github.workspace }}/tests/browser-page-width.cjs'
BUILD_STEP = 'Build or restore each published version'
# The workflow needs every branch for the per-version worktrees, which
# build-versions.sh adds in its own script. Fetching moves no file into
# the pages checkout.
ALLOWED_FETCH = "git fetch --no-tags origin '+refs/heads/*:refs/remotes/origin/*'"
# Commands that bring files from another tree into the checkout. The end
# test keeps show-ref, show-branch and checkout-index apart from show and
# checkout. A plain reset of the checkout is allowed.
GIT_READ = /\bgit\s+(?:-\S+\s+(?:\S+\s+)?)*(?:show|cat-file|checkout|restore|archive|switch|worktree\s+add|read-tree|merge|pull|rebase|cherry-pick)(?![\w-])/
GIT_FETCH = /\bgit\s+(?:-\S+\s+(?:\S+\s+)?)*fetch\b/
# A checkout at the workspace root supplies the scripts that the build step
# runs. It may take the commit of the event, which is a push to pages or a
# run started on pages, or name pages itself. Any other ref or repository
# would put another tree under the same file names.
ROOT_PATHS = [nil, '', '.', './', '${{ github.workspace }}'].freeze
PAGES_REFS = [nil, 'pages', 'refs/heads/pages'].freeze
SAME_REPOSITORY = [nil, '${{ github.repository }}'].freeze

def root_checkout?(step)
  step['uses'].to_s.start_with?('actions/checkout@') && ROOT_PATHS.include?((step['with'] || {})['path'])
end

def other_tree_errors(workflow)
  found = []
  [['workflow', workflow]].concat(workflow.fetch('jobs').map { |name, job| ["job #{name}", job] }).each do |where, body|
    found << "#{where} env sets CLL_WIDTH_CHECKER." if (body['env'] || {}).key?('CLL_WIDTH_CHECKER')
  end
  workflow.fetch('jobs').each do |job, body|
    body.fetch('steps').each do |step|
      where = "#{job} step '#{step['name'] || step['uses']}'"
      run = step['run'].to_s.lines.map { |line| line.sub(/(^|\s)#.*$/, '') }.join
      found << "#{where} reads another tree with git." if run.match?(GIT_READ)
      found << "#{where} fetches with git. If the fetch line must change, change ALLOWED_FETCH in scripts/test-pages-workflow.rb too." if run.lines.any? { |line| line.match?(GIT_FETCH) && line.strip != ALLOWED_FETCH }
      found << "#{where} names main." if run.match?(/\bmain\b/)
      found << "#{where} names main in an action input." if (step['with'] || {}).values.any? { |value| value.to_s.match?(/\bmain\b/) }
      found << "#{where} sets or names the width checker." if run.match?(/CLL_WIDTH_CHECKER|browser-page-width\.cjs/)
      if root_checkout?(step)
        inputs = step['with'] || {}
        found << "#{where} checks out ref #{inputs['ref'].inspect} at the workspace root; only the event's commit or pages may go there." unless PAGES_REFS.include?(inputs['ref'])
        found << "#{where} checks out repository #{inputs['repository'].inspect} at the workspace root." unless SAME_REPOSITORY.include?(inputs['repository'])
      end
      env = step['env'] || {}
      if env.key?('CLL_WIDTH_CHECKER') && !(step['name'] == BUILD_STEP && env['CLL_WIDTH_CHECKER'] == CHECKER)
        found << "#{where} sets CLL_WIDTH_CHECKER."
      end
    end
  end
  found << 'The build job must check out pages at the workspace root.' unless workflow.fetch('jobs').fetch('build').fetch('steps').any? { |step| root_checkout?(step) }
  build = workflow.fetch('jobs').fetch('build').fetch('steps').find { |step| step['name'] == BUILD_STEP }
  unless build && build.fetch('env', {})['CLL_WIDTH_CHECKER'] == CHECKER
    found << 'The width checker must be the pages copy, tests/browser-page-width.cjs.'
  end
  found
end

branch_errors = other_tree_errors(workflow)
errors.concat(branch_errors)
errors << 'tests/browser-page-width.cjs is missing.' unless File.file?(File.expand_path('../tests/browser-page-width.cjs', __dir__))

# Sets one input of the build job's checkout step.
def checkout_input(key, value)
  lambda do |w|
    steps = w.fetch('jobs').fetch('build').fetch('steps')
    checkout = steps.find { |s| s['uses'].to_s.start_with?('actions/checkout@') } || (steps.unshift({ 'uses' => 'actions/checkout@probe' })).first
    (checkout['with'] ||= {})[key] = value
  end
end
# The rule tests itself on a clean pages.yml. If the file already fails
# the rule, the cases add nothing.
if branch_errors.empty?
  # Each of these lines, added as a new step, must fail the rule above. The first
  # is the line this workflow used before issue #486; the others came from
  # the review of its fix.
  [
    'git show origin/main:tests/browser-page-width.cjs > "$RUNNER_TEMP/cll-width/check.cjs"',
    'git checkout origin/main -- tests/browser-page-width.cjs',
    'git restore --source=origin/main tests/browser-page-width.cjs',
    'git show "origin/main:tests/browser-page-width.cjs" > tests/browser-page-width.cjs',
    'git show refs/remotes/origin/main:tests/browser-page-width.cjs > tests/browser-page-width.cjs',
    'git  show origin/main:tests/browser-page-width.cjs > tests/browser-page-width.cjs',
    'git cat-file -p origin/main:tests/browser-page-width.cjs > tests/browser-page-width.cjs',
    'CLL_WIDTH_CHECKER="$PWD/check.cjs" bash scripts/build-versions.sh pages/versions.tsv x y',
    'git -C . archive origin/edition/1.3.7 tests | tar -x',
    'git fetch origin some-branch && git merge FETCH_HEAD',
    'git merge --no-edit origin/edition/1.3.7',
  ].each do |line|
    mutated = Marshal.load(Marshal.dump(workflow))
    mutated.fetch('jobs').fetch('build').fetch('steps') << { 'name' => 'Probe', 'run' => "#{line}\n" }
    errors << "The branch rule misses this line: #{line}" if other_tree_errors(mutated).empty?
  end
  # These lines read no other tree, so the rule must accept them.
  [
    'git show-ref --verify --quiet refs/remotes/origin/baseline/uncll-1.2.16',
    'git worktree prune',
    'git reset --hard',
  ].each do |line|
    mutated = Marshal.load(Marshal.dump(workflow))
    mutated.fetch('jobs').fetch('build').fetch('steps') << { 'name' => 'Probe', 'run' => "#{line}\n" }
    errors << "The branch rule refuses this harmless line: #{line}" unless other_tree_errors(mutated).empty?
  end
  # Each of these settings must fail the rule (true) or pass it (false).
  [['a job env that sets the checker', lambda { |w| w.fetch('jobs').fetch('build')['env'] = { 'CLL_WIDTH_CHECKER' => 'x' } }, true],
   ['a checkout of main', checkout_input('ref', 'main'), true],
   ['a checkout of the default branch', checkout_input('ref', '${{ github.event.repository.default_branch }}'), true],
   ['a checkout of an edition branch', checkout_input('ref', 'edition/1.3.7'), true],
   ['a checkout of another repository', checkout_input('repository', 'someone/cll'), true],
   ['a checkout of pages by name', checkout_input('ref', 'pages'), false],
   ['a checkout of this repository by name', checkout_input('repository', '${{ github.repository }}'), false],
   ['a checkout of an edition branch into a subfolder', lambda { |w|
     w.fetch('jobs').fetch('build').fetch('steps') << { 'uses' => 'actions/checkout@probe', 'with' => { 'path' => 'other', 'ref' => 'edition/1.3.7' } }
   }, false]].each do |what, change, refused|
    mutated = Marshal.load(Marshal.dump(workflow))
    change.call(mutated)
    added = other_tree_errors(mutated)
    if refused
      errors << "The branch rule misses #{what}." if added.empty?
    else
      errors << "The branch rule refuses #{what}: #{added.join(' ')}" unless added.empty?
    end
  end
end
# The Markdown edition workflow (issue #569) may write contents only, and
# one run at a time pushes. It runs when versions.tsv changes on pages,
# or by hand.
markdown = YAML.safe_load(File.read(markdown_path))
errors << 'markdown-edition.yml: top-level permissions must be empty.' unless markdown['permissions'] == {}
markdown_jobs = markdown.fetch('jobs')
errors << 'markdown-edition.yml must have one job, publish.' unless markdown_jobs.keys == ['publish']
publish = markdown_jobs.fetch('publish', {})
errors << 'markdown-edition.yml publish may have contents: write only.' unless publish['permissions'] == { 'contents' => 'write' }
publish.fetch('steps', []).each do |step|
  reference = step['uses']
  next if reference.nil? || reference.start_with?('./')
  errors << "markdown-edition.yml uses an unpinned action: #{reference}" unless reference.match?(/\A[^@]+@[0-9a-f]{40}\z/)
end
unless markdown['concurrency'] == { 'group' => 'markdown-edition', 'cancel-in-progress' => false }
  errors << 'markdown-edition.yml needs the concurrency group markdown-edition, without cancel-in-progress.'
end
# YAML 1.1 reads the key "on" as true.
triggers = markdown[true] || markdown['on'] || {}
unless triggers.key?('workflow_dispatch') &&
       triggers.dig('push', 'branches') == ['pages'] && triggers.dig('push', 'paths') == ['pages/versions.tsv']
  errors << 'markdown-edition.yml must run by hand and on pushes to pages that change pages/versions.tsv.'
end
unless publish.fetch('steps', []).any? { |step| step['run'].to_s.include?('bash scripts/markdown-edition.sh pages/versions.tsv') }
  errors << 'markdown-edition.yml must run scripts/markdown-edition.sh.'
end

abort errors.join("\n") unless errors.empty?
puts 'Pages workflow: direct actions are pinned, each job has its required permissions, runners and tool pins match the cache keys, Prince is hash-checked, and the deploy runs only pages code, with the pages copy of the width checker. Markdown edition workflow: pinned, contents: write only, one run at a time.'

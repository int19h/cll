#!/bin/bash
#
# Derive the site addresses for the Pages deploy (issue #576).
#
# Two repositories are different things: the workflow repository (the
# fork itself: deploy, releases, build cache and the Pages lookup) and
# the display repository (the one that links in pages name). This
# script never changes GITHUB_REPOSITORY: it stays the workflow
# repository for every release, cache and Pages operation. The display
# address goes to later steps as DISPLAY_REPO_URL.
#
# Environment in:
#   GITHUB_REPOSITORY   the workflow repository (runner-provided)
#   GITHUB_SERVER_URL   its server (runner-provided)
#   GH_TOKEN            token for the Pages lookup
#   SITE_URL_VAR        repository variable SITE_URL (site override)
#   SITE_REPOSITORY_VAR repository variable SITE_REPOSITORY (display)
#   OG_IMAGE_URL_VAR    repository variable OG_IMAGE_URL: a preview
#                       address, or "none" to turn the preview off
# Environment out (appended to $GITHUB_ENV, or printed when it is unset):
#   SITE_URL            the site address, with a trailing slash
#   DISPLAY_REPO_URL    the full display repository address
#   OG_IMAGE_URL        only for an override or for "none" (explicitly
#                       empty, which assembly reads as off). Unset keeps
#                       the default: the PNG at the site address.
set -euo pipefail

repo="${GITHUB_REPOSITORY:?missing GITHUB_REPOSITORY (the workflow repository)}"
server="${GITHUB_SERVER_URL:-https://github.com}"
display_repo="${SITE_REPOSITORY_VAR:-$repo}"
display_url="${server%/}/$display_repo"

if [ -n "${SITE_URL_VAR:-}" ]; then
  # The explicit site override never needs the API.
  site_url="$SITE_URL_VAR"
else
  # A failed lookup (nonzero exit, whatever it printed) or an empty
  # html_url must not become an address. Nothing is written before
  # this check passes.
  if ! site_url="$(gh api "repos/$repo/pages" --jq '.html_url // empty' 2>/dev/null)"; then
    echo "derive-site-addresses: could not read the Pages configuration for $repo; enable Pages (source: GitHub Actions) or set the SITE_URL repository variable" >&2
    exit 1
  fi
  if [ -z "$site_url" ]; then
    echo "derive-site-addresses: could not read the Pages configuration for $repo; enable Pages (source: GitHub Actions) or set the SITE_URL repository variable" >&2
    exit 1
  fi
fi
case "$site_url" in */) ;; *) site_url="$site_url/" ;; esac

out="${GITHUB_ENV:-}"
{
  printf 'SITE_URL=%s\n' "$site_url"
  printf 'DISPLAY_REPO_URL=%s\n' "$display_url"
  if [ "${OG_IMAGE_URL_VAR:-}" = none ]; then
    printf 'OG_IMAGE_URL=\n'
  elif [ -n "${OG_IMAGE_URL_VAR:-}" ]; then
    printf 'OG_IMAGE_URL=%s\n' "$OG_IMAGE_URL_VAR"
  fi
} >> "${out:-/dev/stdout}"
echo "site=$site_url display=$display_url workflow-repository=$server/$repo"

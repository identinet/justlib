# Copyright 2024 - 2025, identinet GmbH. All rights reserved.
# SPDX-License-Identifier: MIT

import './_manifest.just'

# Automatically determines the repository URL

export GIT_CLIFF_REPO_URL := replace_regex(replace_regex(`git config --get remote.origin.url`, '^git@', 'https://'), '\.git$', '')
export GIT_CLIFF_CONFIG := if path_exists(justfile_directory() / "cliff.toml") == "true" { justfile_directory() / "cliff.toml" } else { source_directory() / "cliff.toml" }

# Bump version. LEVEL can be one of: major, minor, patch, alpha, beta, rc, release (release strips any alpha, beta,
# build and rc suffixes) or directly the desired version number.
[group('release')]
bump LEVEL="patch" BUILDNR="":
    #!/usr/bin/env nu
    use std/log
    def dbg [] {
      let d = $in
      print $"data: ($d)"
      $d
    }
    let level = "{{ LEVEL }}"
    let buildnr = "{{ BUILDNR }}"
    let manifest = "{{ MANIFEST }}"
    let is_jj_repo = if (do -i {jj workspace root} | complete).exit_code == 0 { true } else { false }
    let is_main = if $is_jj_repo { do {jj log -r "trunk()::@" -T '"1\n"' --no-graph} | complete | $in.stdout | lines | length | $in > 0} else { do {git rev-parse --abbrev-ref HEAD} | complete | $in.stdout | str trim | $in in [main master] }
    if (not $is_main) {
      log error "A new release can only be created on the main branch."
      exit 1
    }
    # let is_empty = if $is_jj_repo { do {jj log -r @ -T 'if(empty, "empty")' --no-graph} | complete | $in.stdout ==
    # "empty" } else { do {git status --porcelain} | complete | $in.stdout | lines | length | $in == 0 }
    let is_empty = do {git status --porcelain} | complete | $in.stdout | lines | length | $in == 0
    if (not $is_empty) {
      log error "Repository contains uncommited changes."
      exit 1
    }
    let current_version = open $manifest | $in.version | into semver | to text
    let new_version = if not ($level in [major, minor, patch, alpha, beta, rc, release]) {
      $level
    } else {
      $current_version | semver bump $level
    } | semver bump release -b (if ($buildnr | is-not-empty) { $"build.($buildnr)" } else { "" }) | to text
    log info "\nChangelog:\n"
    git cliff --strip all -u -t $new_version
    input -s $"\nVersion will be bumped from ($current_version) to ($new_version)\nPress enter to confirm.\n"
    open $manifest | upsert version $new_version | save -f $manifest
    just _bump_files $current_version $new_version
    git cliff -t $new_version -o - | save -f CHANGELOG.md
    if not $is_jj_repo { git add -A }
    let msg = $"Release version ($new_version)"
    if $is_jj_repo { jj describe -m $msg } else { git commit -n -m $msg }
    let new_tag = pwd | path split | reverse | drop (if $is_jj_repo { jj workspace root } else { git rev-parse --show-toplevel } | path split | length) | reverse | append $new_version | str join "/"
    if $is_jj_repo { jj sign; jj tag set $new_tag; jj tag track $new_tag } else { git tag -s -m $new_tag $new_tag }
    if $is_jj_repo { jj bookmark advance -t @-; jj git push --tracked } else { git push --atomic origin refs/heads/main $"refs/tags/($new_tag)" }
    let is_github = do {git remote get-url origin} | complete | $in.stdout | str trim | str contains github.com
    let github_repo = $env | default "" GITHUB_REPO | get GITHUB_REPO
    if $is_github {
      git cliff --strip all --current | gh release create -F - $new_tag
    } else if ($github_repo | is-not-empty) {
      # waiting for commit to propagate
      sleep 5sec
      git cliff --strip all --current | gh release create -R $github_repo -F - $new_tag
    } else {
      "Not creating a gitub release"
    }

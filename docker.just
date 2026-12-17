# Copyright 2024 - 2025, identinet GmbH. All rights reserved.
# SPDX-License-Identifier: MIT

import './default.just'
import './_manifest.just'

# Build image
[group('ci')]
docker-build: githooks
    #!/usr/bin/env nu
    let norebuild = $env | default "" NOREBUILD | get NOREBUILD
    if ($norebuild | is-not-empty) {
        exit 0
    }
    let manifest = open "{{ MANIFEST }}"
    let image = $"($manifest.registry.name)/($manifest.name):($manifest.version | str replace -a '+' '-')"
    print -e $"Building image ($image)"
    # INFO: ?submodules=1# is required, see https://discourse.nixos.org/t/get-nix-flake-to-include-git-submodule/30324/3
    # Due to a bug, TMPDIR must be unset when running nix build inside a nix develop shell https://github.com/NixOS/nix/issues/10753
    TMPDIR= nix build '.?submodules=1#docker'

# List image conents without running the container
[group('ci')]
docker-ls: docker-load
    #!/usr/bin/env nu
    # support pre-built image and streamed
    let norebuild = $env | default "" NOREBUILD | get NOREBUILD
    if ($norebuild | is-not-empty) {
        exit 0
    }
    let manifest = open "{{ MANIFEST }}"
    let container_name = $"($manifest.name)_($manifest.version | str replace -a '+' '-')"
    let image = $"($manifest.registry.name)/($manifest.name):($manifest.version | str replace -a '+' '-')"
    docker create --name $container_name $image
    docker export $container_name | tar tv
    docker rm $container_name | ignore

# Load image locally
[group('ci')]
docker-load: docker-build
    #!/usr/bin/env nu
    # support pre-built image and streamed
    let norebuild = $env | default "" NOREBUILD | get NOREBUILD
    if ($norebuild | is-not-empty) {
        exit 0
    }
    let manifest = (open "{{ MANIFEST }}")
    let image = $"($manifest.registry.name)/($manifest.name):($manifest.version | str replace -a '+' '-')"
    let mimetype = file -L -i result | parse --regex "result: (?P<mimetype>[^;]+)" | $in.0.mimetype
    # if $mimetype == "application/gzip" { cat ./result } else { ./result } | docker load
    if $mimetype == "application/gzip" { cat ./result } else { ./result } | skopeo copy docker-archive:/dev/stdin $"docker-daemon:($image)"

# Run image locally
[group('ci')]
docker-run NOREBUILD=env("NOREBUILD", ""):
    #!/usr/bin/env nu
    $env.NOREBUILD = "{{ NOREBUILD }}"
    just docker-load
    let manifest = open "{{ MANIFEST }}"
    let image = $"($manifest.registry.name)/($manifest.name):($manifest.version | str replace -a '+' '-')"
    let cmd = [docker run -P --name $manifest.name -it --rm $image]
    print -e (["Executing:", ...$cmd] | str join " ")
    run-external $cmd

# Run shell image locally
[group('ci')]
docker-run-sh NOREBUILD=env("NOREBUILD", "") CMD="/bin/sh":
    #!/usr/bin/env nu
    $env.NOREBUILD = "{{ NOREBUILD }}"
    just docker-load
    let manifest = open "{{ MANIFEST }}"
    let image = $"($manifest.registry.name)/($manifest.name):($manifest.version | str replace -a '+' '-')"
    let cmd = [docker run -P --name $manifest.name -it --rm --entrypoint "{{ CMD }}" $image]
    print -e (["Executing:" ...$cmd] | str join " ")
    run-external $cmd

# Inspect image
[group('ci')]
docker-inspect: docker-build
    #!/usr/bin/env nu
    let manifest = open "{{ MANIFEST }}"
    let image = {
      RepoTags: [$manifest.version],
      Name: $"($manifest.registry.name)/($manifest.name)",
      Digest: $"Refer to just docker-inspect-registry after pushing the image",
    }
    # support pre-built image and streamed
    let mimetype = file -L -i result | parse --regex "result: (?P<mimetype>[^;]+)" | $in.0.mimetype
    if $mimetype == "application/gzip" { cat ./result } else { ./result } | skopeo inspect --config docker-archive:/dev/stdin | from json | merge $image | table -e -w 200

# Inspect image in registry
[group('ci')]
docker-inspect-registry:
    #!/usr/bin/env nu
    let manifest = open "{{ MANIFEST }}"
    let image = $"($manifest.registry.name)/($manifest.name)"
    print -e (["Executing:" skopeo inspect $"docker://($image):($manifest.version | str replace -a '+' '-')"] | str join " ")
    let data = skopeo inspect $"docker://($image):($manifest.version | str replace -a '+' '-')" | from json
    $data | merge { Image: $"($image):($manifest.version | str replace -a '+' '-')@($data | get -o Digest)" } | table -e -w 200

# Push image
[group('ci')]
docker-push: docker-build
    #!/usr/bin/env nu
    let manifest = open "{{ MANIFEST }}"
    let image = $"($manifest.registry.name)/($manifest.name)"
    let mimetype = file -L -i result | parse --regex "result: (?P<mimetype>[^;]+)" | $in.0.mimetype
    if $mimetype == "application/gzip" { cat ./result } else { ./result } | skopeo copy docker-archive:/dev/stdin $"docker://($image):($manifest.version | str replace -a '+' '-')"
    just docker-inspect-registry

# Build application and pushes image - run `just bump` first
[group('release')]
release: docker-push

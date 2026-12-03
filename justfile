# List the available recipes.
default:
    @just --list

# Format every file in the repository.
fmt:
    cd dev && nix fmt

# Fail if any file is not formatted.
fmt-check:
    cd dev && nix fmt -- --fail-on-change

# Fail on whitespace errors in the latest commit.
whitespace:
    git diff --check HEAD^ HEAD

# Run the flake checks, including formatting and the hook tests.
check:
    cd dev && nix flake check -L

# Push this system's pinned hk to ryoppippi.cachix.org; needs CACHIX_AUTH_TOKEN.
cache-push:
    nix build .#hk --no-link --print-out-paths | nix run --inputs-from . nixpkgs#cachix -- push ryoppippi

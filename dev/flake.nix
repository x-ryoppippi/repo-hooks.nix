{
  description = "Development environment for repo-hooks.nix";

  nixConfig = {
    extra-substituters = [ "https://ryoppippi.cachix.org" ];
    extra-trusted-public-keys = [
      "ryoppippi.cachix.org-1:b2LbtWNvJeL/qb1B6TYOMK+apaCps4SCbzlPRfSQIms="
    ];
  };

  inputs = {
    # hk comes from the root flake built with its pinned nixpkgs, as consumers get it, so
    # development shares that nixpkgs and the binary cache.
    nixpkgs.follows = "repo-hooks/nixpkgs";
    flake-parts.url = "github:hercules-ci/flake-parts";
    repo-hooks.url = "path:..";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        inputs.treefmt-nix.flakeModule
        inputs.repo-hooks.flakeModules.default
      ];

      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      perSystem =
        {
          config,
          lib,
          pkgs,
          ...
        }:
        let
          treefmt = lib.getExe config.treefmt.build.wrapper;
        in
        {
          treefmt = {
            projectRoot = ./..;
            projectRootFile = "justfile";
            programs = {
              nixfmt.enable = true;
              deadnix.enable = true;
              statix.enable = true;
              typos.enable = true;
            };
            # `sed -i` rewrites every file it is given, and treefmt's --fail-on-change reads a
            # new mtime as a change, so only files that hold trailing whitespace are edited.
            settings.formatter.trailing-whitespace = {
              command = lib.getExe (
                pkgs.writeShellApplication {
                  name = "trim-trailing-whitespace";
                  runtimeInputs = [
                    pkgs.gnugrep
                    pkgs.gnused
                  ];
                  text = ''
                    for file; do
                      status=0
                      grep -aqE -e '[[:space:]]+$' -- "$file" || status=$?
                      case $status in
                        0) sed -i -E 's/[[:space:]]+$//' -- "$file" ;;
                        1) ;;
                        *) exit "$status" ;;
                      esac
                    done
                  '';
                }
              );
              includes = [ "*" ];
            };
          };

          repo-hooks = {
            src = ./..;
            settings.hooks.pre-commit = {
              fix = true;
              stash = "git";
              steps.treefmt = {
                glob = "**/*";
                check = "${treefmt} --fail-on-change --no-cache {{files}}";
                fix = "${treefmt} {{files}}";
              };
            };
          };

          checks =
            import ../tests {
              inherit pkgs;
              hk = config.repo-hooks.package;
            }
            // {
              # The cached hk itself, so CI builds and pushes exactly what consumers fetch.
              hk = config.repo-hooks.package;
              # Callers read the option, and its old name, so both hold the module the config amends.
              amends-option =
                assert config.repo-hooks.amends == "hk:/Config.pkl";
                assert config.repo-hooks.schema == config.repo-hooks.amends;
                pkgs.emptyFile;
            };

          devShells.default = pkgs.mkShellNoCC {
            packages = [
              config.repo-hooks.runner
              config.treefmt.build.wrapper
              pkgs.just
            ];
            inherit (config.repo-hooks) shellHook;
          };
        };
    };
}

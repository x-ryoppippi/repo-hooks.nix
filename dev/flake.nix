{
  description = "Development environment for repo-hooks.nix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    hk = {
      url = "github:jdx/hk";
      flake = false;
    };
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
        (import ../modules/flake-module.nix inputs.hk)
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
            projectRootFile = "flake.nix";
            programs = {
              nixfmt.enable = true;
              deadnix.enable = true;
              statix.enable = true;
              typos.enable = true;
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

          checks = import ../tests {
            inherit pkgs;
            inherit (config.repo-hooks) schema;
            hk = config.repo-hooks.package;
          };

          devShells.default = pkgs.mkShellNoCC {
            packages = [
              config.repo-hooks.runner
              config.treefmt.build.wrapper
            ];
            inherit (config.repo-hooks) shellHook;
          };
        };
    };
}

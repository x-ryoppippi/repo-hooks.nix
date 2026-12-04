{
  description = "Declare a repository's git hooks in Nix, run by hk, one config per worktree";

  nixConfig = {
    extra-substituters = [ "https://ryoppippi.cachix.org" ];
    extra-trusted-public-keys = [
      "ryoppippi.cachix.org-1:b2LbtWNvJeL/qb1B6TYOMK+apaCps4SCbzlPRfSQIms="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    hk = {
      url = "github:jdx/hk";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      hk,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
    in
    {
      # Built from this flake's own nixpkgs, so every consumer gets the same store path and
      # with it the binary cache.
      packages = nixpkgs.lib.genAttrs systems (
        system:
        let
          built = import ./lib/hk-from-source.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            src = hk;
          };
        in
        {
          hk = built;
          default = built;
        }
      );

      flakeModules.default = import ./modules/flake-module.nix {
        hkSource = hk;
        inherit nixpkgs;
        inherit (self) packages;
      };
      flakeModule = self.flakeModules.default;

      lib.mkRepoHooks = import ./lib/mk-repo-hooks.nix;
    };
}

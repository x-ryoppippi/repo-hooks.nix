{
  description = "Declare a repository's git hooks in Nix, run by hk, one config per worktree";

  inputs.hk = {
    url = "github:jdx/hk";
    flake = false;
  };

  outputs =
    { hk, ... }:
    {
      flakeModules.default = import ./modules/flake-module.nix hk;
      lib.mkRepoHooks = import ./lib/mk-repo-hooks.nix;
    };
}

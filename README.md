# repo-hooks.nix

A flake-parts module for declaring a repository's git hooks in Nix. [hk](https://github.com/jdx/hk) runs them.

Maintained by [@ryoppippi](https://github.com/ryoppippi).

- Hooks call tools from the Nix store directly, so they do not depend on the dev shell having set `PATH`.
- With hk's `fix = true`, what a fixer changes goes into the commit, and unstaged edits in the same files are set aside and put back.
- Every linked worktree runs the hooks of the branch it has checked out.
- Hooks are registered as Git 2.54+ config-based hooks; `.git/hooks` is not used. An older Git skips them silently, so the dev shell warns when the `git` on `PATH` is older.

It is written from scratch against hk's documented CLI and its `pkl/Config.pkl` schema.

## Usage

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    repo-hooks.url = "github:x-ryoppippi/repo-hooks.nix";
  };

  outputs =
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [ inputs.repo-hooks.flakeModules.default ];
      systems = [ "aarch64-darwin" "x86_64-linux" ];

      perSystem =
        { config, lib, pkgs, ... }:
        {
          repo-hooks.settings.hooks.pre-commit = {
            fix = true;
            stash = "git";
            steps.nixfmt = {
              glob = "*.nix";
              check = "${lib.getExe pkgs.nixfmt} --check {{files}}";
              fix = "${lib.getExe pkgs.nixfmt} {{files}}";
            };
          };

          devShells.default = pkgs.mkShellNoCC {
            packages = [ config.repo-hooks.runner ];
            inherit (config.repo-hooks) shellHook;
          };
        };
    };
}
```

`inputs.repo-hooks.flakeModule` is the same module, the name git-hooks.nix and treefmt-nix use.

`settings` is hk's [`hk.pkl`](https://hk.jdx.dev/configuration) in Nix form. Attribute sets become Pkl objects. Where Config.pkl declares a property as a `Mapping`, such as `hooks` or `steps`, the attribute names inside it are written as keys.

Entering the dev shell sets the hooks up. `checks.repo-hooks` runs the `pre-commit` hook in check mode over the whole tree; `repo-hooks.check.enable = false` drops it.

hk is built from [jdx/hk](https://github.com/jdx/hk) with this flake's own nixpkgs, and CI pushes that build to [ryoppippi.cachix.org](https://ryoppippi.cachix.org). To fetch it rather than compile it, trust the cache in your flake and leave `repo-hooks`' `nixpkgs` input unfollowed, since following your own nixpkgs changes the build:

```nix
nixConfig = {
  extra-substituters = [ "https://ryoppippi.cachix.org" ];
  extra-trusted-public-keys = [ "ryoppippi.cachix.org-1:b2LbtWNvJeL/qb1B6TYOMK+apaCps4SCbzlPRfSQIms=" ];
};
```

To use nixpkgs' hk instead, set `repo-hooks.package = pkgs.hk;` and `repo-hooks.schema = "${pkgs.hk.src}/pkl/Config.pkl";`.

## Options

| Option | Default | |
| --- | --- | --- |
| `package` | hk from the `hk` input, cached | The hk that runs the hooks. |
| `git` | git from this flake's nixpkgs | The Git that registers the hooks; it must be 2.54 or later. |
| `schema` | `pkl/Config.pkl` from the `hk` input | The schema `hk.pkl` amends; match it to `package`. |
| `settings` | `{ }` | `hk.pkl` in Nix form. |
| `src` | `self` | The tree `checks.repo-hooks` runs over. |
| `check.enable`, `check.hook` | `true`, `"pre-commit"` | `checks.repo-hooks`. |
| `removePreCommitHooks` | `true` | Delete what pre-commit or prek installed (as git-hooks.nix does) when the dev shell starts, since Git would run those scripts too. |

Read-only: `configFile` (the generated `hk.pkl`), `runner` (an `hk` that reads it unless `HK_FILE` is set), `shellHook`.

## Worktrees

`.git/config` is shared by all linked worktrees, so the hook commands stored there contain no store path. Each starts the `runner` that the committing worktree recorded in its own git directory (`git rev-parse --git-path repo-hooks-runner`) when its dev shell last started. A worktree that has never started its dev shell refuses commits with a message; `HK=0` skips the hooks.

## Migrating from git-hooks.nix

Swap the `git-hooks` input and its `pre-commit` settings for `repo-hooks`, and its `shellHook` for `config.repo-hooks.shellHook`. The first dev shell start removes the pre-commit/prek scripts, `core.hooksPath` and `.pre-commit-config.yaml` link left behind.

## Development

```sh
nix develop ./dev
just --list
```

## Sponsors

<p align="center">
    <a href="https://coderabbit.link/ryoppippi"><picture><source media="(prefers-color-scheme: dark)" srcset="./docs/assets/coderabbit-logo-dark.svg"><img src="./docs/assets/coderabbit-logo.svg" alt="CodeRabbit" width="140"></picture></a>
    &nbsp;&nbsp;
    <a href="https://blacksmith.sh"><picture><source media="(prefers-color-scheme: dark)" srcset="./docs/assets/blacksmith-logo-dark.svg"><img src="./docs/assets/blacksmith-logo.svg" alt="CI powered by Blacksmith" width="140"></picture></a>
</p>

<p align="center">
    <a href="https://github.com/sponsors/ryoppippi">
        <img src="https://sponsors.ryoppippi.com/sponsors.png" alt="Sponsors">
    </a>
</p>

## Licence

MIT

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
      imports = [ inputs.repo-hooks.flakeModule ];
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

The module is also exported as `flakeModules.default`.

`settings` is hk's [`hk.pkl`](https://hk.jdx.dev/configuration) in Nix form. Attribute sets become Pkl objects. Where Config.pkl declares a property as a `Mapping`, such as `hooks` or `steps`, the attribute names inside it are written as keys.

Entering the dev shell sets the hooks up. With [direnv](https://direnv.net), commit an `.envrc` that loads it, and entering the directory is enough:

```sh
use flake        # or `use flake ./dev` for a dev subflake
```

`checks.repo-hooks` runs the `pre-commit` hook in check mode over the whole tree; `repo-hooks.check.enable = false` drops it.

hk is built from [jdx/hk](https://github.com/jdx/hk) with this flake's own nixpkgs, and CI pushes that build to [ryoppippi.cachix.org](https://ryoppippi.cachix.org). To fetch it rather than compile it, trust the cache in your flake and leave `repo-hooks`' `nixpkgs` input unfollowed, since following your own nixpkgs changes the build:

```nix
nixConfig = {
  extra-substituters = [ "https://ryoppippi.cachix.org" ];
  extra-trusted-public-keys = [ "ryoppippi.cachix.org-1:b2LbtWNvJeL/qb1B6TYOMK+apaCps4SCbzlPRfSQIms=" ];
};
```

To use nixpkgs' hk instead, set `repo-hooks.package = pkgs.hk;`.

## Your own hk.pkl

`amends` can point at an `hk.pkl` of your own, written in Pkl and amending `hk:/Config.pkl`; `settings` is then written on top of it. This suits what Nix cannot express, such as hk's [builtins](https://hk.jdx.dev/builtins), and leaves store paths to Nix:

```nix
repo-hooks = {
  amends = ./hk.pkl;
  settings.hooks.pre-commit.steps.treefmt.check = "${treefmt} --fail-on-change {{files}}";
};
```

A path is copied to the store on its own. When `hk.pkl` imports files beside it, copy them together and point into the copy:

```nix
amends = "${lib.fileset.toSource {
  root = ./.;
  fileset = lib.fileset.unions [ ./hk.pkl ./hk ];
}}/hk.pkl";
```

Builtins call their tools by name, so those must be on the hook's `PATH`; when one is missing, hk only suggests installing it with mise. Override a builtin's `check` and `fix` with store paths so the hooks do not depend on what the committing shell has installed.

## Options

| Option | Default | |
| --- | --- | --- |
| `package` | hk from the `hk` input, cached | The hk that runs the hooks. |
| `git` | git from this flake's nixpkgs | The Git that registers the hooks; it must be 2.54 or later. |
| `amends` | the Config.pkl of `package` | The Pkl module `hk.pkl` amends: `hk:/Config.pkl` for hk 2.15.0 and later, which serve it from the binary, `pkl/Config.pkl` of the source for older ones, or [your own `hk.pkl`](#your-own-hkpkl). `schema` is accepted as an alias. |
| `settings` | `{ }` | `hk.pkl` in Nix form. |
| `src` | `self` | The tree `checks.repo-hooks` runs over. |
| `check.enable`, `check.hook` | `true`, `"pre-commit"` | `checks.repo-hooks`. |
| `removePreCommitHooks` | `true` | Delete what pre-commit or prek installed (as git-hooks.nix does) when the dev shell starts, since Git would run those scripts too. |

Read-only: `configFile` (the generated `hk.pkl`), `runner` (an `hk` that reads it unless `HK_FILE` is set), `shellHook`.

## Worktrees

`.git/config` is shared by all linked worktrees, so the hook commands stored there contain no store path. Each starts the `runner` that the committing worktree recorded in its own git directory (`git rev-parse --git-path repo-hooks-runner`) when its dev shell last started. A worktree that has never started its dev shell refuses commits with a message; `HK=0` skips the hooks. The record is also a GC root, so a garbage collection does not remove the runner.

Because the configuration is shared, the first worktree to start the new dev shell switches all of them over. Worktrees on branches that still use another hook setup need to rebase onto the change, or commit with `HK=0`.

## Migrating from git-hooks.nix

Swap the `git-hooks` input and `inputs.git-hooks.flakeModule` for `repo-hooks` and `inputs.repo-hooks.flakeModule`, its `pre-commit` settings for `repo-hooks.settings` in hk's form, and its `shellHook` for `config.repo-hooks.shellHook`. The first dev shell start removes what git-hooks.nix left behind: the pre-commit/prek scripts, `core.hooksPath`, the `.pre-commit-config.yaml` link and the `pre-commit-config.yaml` GC root in the git directory.

Two differences to expect:

- hk inserts `{{files}}` shell-quoted, but other template variables such as `{{commit_msg_file}}` as they are; quote those yourself.
- A fixer that writes files it was not given, such as a schema generator, needs a `stage` list naming those files, or they stay unstaged.

## Development

```sh
nix develop ./dev
just --list
```

## Sponsors

<p align="center">
    <a href="https://github.com/sponsors/ryoppippi">
        <picture>
            <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/x-ryoppippi/.github/main/sponsors/sponsors.dark.svg">
            <img src="https://raw.githubusercontent.com/x-ryoppippi/.github/main/sponsors/sponsors.svg" alt="Sponsors">
        </picture>
    </a>
</p>

<p align="center">
    <a href="https://coderabbit.link/ryoppippi">CodeRabbit</a> ·
    <a href="https://blacksmith.sh">Blacksmith</a> ·
    <a href="https://github.com/sponsors/ryoppippi">Sponsor ryoppippi</a>
</p>

## Licence

MIT

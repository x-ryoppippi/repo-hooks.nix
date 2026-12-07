{
  hkSource,
  nixpkgs,
  packages,
}:
{ lib, self, ... }:
{
  perSystem =
    {
      config,
      pkgs,
      system,
      ...
    }:
    let
      cfg = config.repo-hooks;
      built = import ../lib/mk-repo-hooks.nix {
        inherit pkgs;
        inherit (cfg)
          git
          amends
          settings
          removePreCommitHooks
          ;
        hk = cfg.package;
        checkSrc = cfg.src;
        checkHook = cfg.check.hook;
      };
    in
    {
      imports = [ (lib.mkRenamedOptionModule [ "repo-hooks" "schema" ] [ "repo-hooks" "amends" ]) ];

      options.repo-hooks = {
        package = lib.mkOption {
          type = lib.types.package;
          default =
            packages.${system}.hk or (import ../lib/hk-from-source.nix {
              inherit pkgs;
              src = hkSource;
            });
          defaultText = lib.literalMD ''
            hk from the `hk` input (github:jdx/hk), built with this flake's pinned nixpkgs so the
            binary cache applies; on other systems, with `pkgs`
          '';
          description = "The hk that runs the hooks.";
        };

        git = lib.mkOption {
          type = lib.types.package;
          default = nixpkgs.legacyPackages.${system}.git;
          defaultText = lib.literalMD "git from this flake's pinned nixpkgs";
          description = ''
            The Git that registers the hooks. hk registers config-based hooks only with Git 2.54
            or later, so this does not come from the consumer's nixpkgs, which may be older.
          '';
        };

        amends = lib.mkOption {
          type = lib.types.either lib.types.str lib.types.path;
          default = import ../lib/hk-config-pkl.nix { inherit lib; } cfg.package;
          defaultText = lib.literalMD ''
            the Config.pkl of `package`: `hk:/Config.pkl` from hk 2.15.0 on, `pkl/Config.pkl`
            of its source before that
          '';
          description = ''
            The Pkl module the generated hk.pkl amends: hk's Config.pkl, or an hk.pkl of your own
            that amends it. `settings` is written on top of it. A path is copied to the store on
            its own, so a module that imports files beside it needs them copied with it.
          '';
        };

        settings = lib.mkOption {
          type = lib.types.submodule { freeformType = (pkgs.formats.json { }).type; };
          default = { };
          description = ''
            hk.pkl in Nix form. Attribute sets become Pkl objects; inside a property that
            Config.pkl declares as a `Mapping` (for example `hooks` or `steps`), attribute
            names are written as keys. Call tools by their store path.
          '';
        };

        src = lib.mkOption {
          type = lib.types.path;
          default = self;
          defaultText = lib.literalExpression "self";
          description = "The tree `checks.repo-hooks` runs over.";
        };

        check = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Whether to define `checks.repo-hooks`.";
          };
          hook = lib.mkOption {
            type = lib.types.str;
            default = "pre-commit";
            description = "The hook `checks.repo-hooks` runs in check mode over every file of `src`.";
          };
        };

        removePreCommitHooks = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Whether the shell hook deletes what pre-commit or prek installed (as git-hooks.nix
            does): their hook scripts, a core.hooksPath pointing at them, and the
            `.pre-commit-config.yaml` link. Git would otherwise run those scripts as well.
          '';
        };

        configFile = lib.mkOption {
          type = lib.types.package;
          readOnly = true;
          description = "The generated hk.pkl.";
        };

        runner = lib.mkOption {
          type = lib.types.package;
          readOnly = true;
          description = "An `hk` command that reads `configFile` unless HK_FILE is set. Put it in the dev shell to run hk by hand.";
        };

        shellHook = lib.mkOption {
          type = lib.types.str;
          readOnly = true;
          description = "Sets up the git hooks for the current worktree; use it as, or in, a dev shell's shellHook.";
        };
      };

      config = lib.mkMerge [
        { repo-hooks = { inherit (built) configFile runner shellHook; }; }
        (lib.mkIf cfg.check.enable { checks.repo-hooks = built.check; })
      ];
    };
}

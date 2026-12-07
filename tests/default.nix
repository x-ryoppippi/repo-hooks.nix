{
  pkgs,
  hk,
}:
let
  inherit (pkgs) lib;
  grep = "${pkgs.gnugrep}/bin/grep";

  sample = pkgs.runCommand "repo-hooks-sample" { } ''
    mkdir $out
    echo fine >$out/fine.txt
  '';

  hooksFor =
    settings:
    import ../lib/mk-repo-hooks.nix {
      inherit
        pkgs
        hk
        settings
        ;
      checkSrc = sample;
    };

  # The events the suite puts hooks on; tests that read registrations back use this list.
  guarded = [
    "commit-msg"
    "post-merge"
    "pre-commit"
    "pre-push"
  ];

  # Refuses content containing `word`: staged files, and the message on commit-msg.
  wordCheck = word: target: "! ${grep} -qw ${word} ${target}";
  guardStep = word: {
    glob = "**/*";
    check = wordCheck word "{{files}}";
  };

  # Every guarded event refuses `word`, so whichever hook git runs shows up.
  guard =
    word:
    hooksFor {
      hooks = lib.listToAttrs (
        map (event: {
          name = event;
          value.steps."no-${word}" =
            if event == "commit-msg" then { check = wordCheck word "{{commit_msg_file}}"; } else guardStep word;
        }) guarded
      );
    };
  noRed = guard "red";
  noBlue = guard "blue";

  # Top-level steps only; hk turns them into a pre-commit hook.
  topLevel = hooksFor { steps.no-red = guardStep "red"; };

  withCheckout = hooksFor {
    hooks = {
      pre-commit.steps.no-red = guardStep "red";
      post-checkout.steps.nothing.check = "${pkgs.coreutils}/bin/true";
    };
  };

  # Rewrites "tabs" to "spaces" in staged *.txt files.
  respace = hooksFor {
    hooks.pre-commit = {
      fix = true;
      stash = "git";
      steps.respace = {
        glob = "*.txt";
        check = wordCheck "tabs" "{{files}}";
        fix = "${pkgs.gnused}/bin/sed -i s/tabs/spaces/ {{files}}";
      };
    };
  };

  # An hk.pkl of one's own, importing a file beside it and a builtin, with `settings` on top.
  ownPkl = import ../lib/mk-repo-hooks.nix {
    inherit pkgs hk;
    amends = "${
      pkgs.runCommand "own-hk-pkl" { } ''
        mkdir $out
        cat >$out/steps.pkl <<'EOF'
        import "hk:/Builtins.pkl"
        import "hk:/Config.pkl"

        steps: Mapping<String, Config.Step> = new {
          ["no-red"] { glob = "**/*"; check = "${wordCheck "red" "{{files}}"}" }
          ["formatter"] = (Builtins.prettier) { check = "${wordCheck "green" "{{files}}"}"; fix = null }
        }
        EOF
        cat >$out/hk.pkl <<'EOF'
        amends "hk:/Config.pkl"
        import "steps.pkl" as shared

        hooks { ["pre-commit"] { steps = shared.steps } }
        EOF
      ''
    }/hk.pkl";
    settings.hooks.pre-commit.steps.no-blue = guardStep "blue";
  };

  scenario =
    name: body:
    pkgs.runCommand "repo-hooks-${name}"
      {
        nativeBuildInputs = [ pkgs.git ];
        # hk loads its HTTPS client with any config; the Linux sandbox has no CA bundle.
        SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
      }
      ''
        export HOME=$TMPDIR NO_COLOR=1 GIT_CONFIG_NOSYSTEM=1
        git config --global user.name tester
        git config --global user.email tester@localhost
        git config --global init.defaultBranch trunk

        die() { echo "not ok: $*" >&2; exit 1; }
        # Each writes a file whose name is also its content and its commit message.
        commit_ok() {
          echo "$1" >"$1" && git add "$1"
          git commit -qm "$1" 2>"$TMPDIR/log" || { cat "$TMPDIR/log" >&2; die "$PWD refused $1"; }
        }
        commit_refused() {
          echo "$1" >"$1" && git add "$1"
          ! git commit -qm "$1" 2>"$TMPDIR/log" || die "$PWD took $1"
          git rm -qf --cached "$1" && rm "$1"
        }
        recorded() { cat "$(git rev-parse --git-path repo-hooks-runner)" 2>/dev/null; }

        git init -q "$TMPDIR/main" && cd "$TMPDIR/main"
        git commit -q --allow-empty -m root

        ${body}

        touch $out
      '';
in
{
  # Worktrees

  worktree-runs-own-branch = scenario "worktree-runs-own-branch" ''
    git worktree add -q "$TMPDIR/second" 2>/dev/null
    git worktree add -q "$TMPDIR/bare-shell" 2>/dev/null

    ( ${noRed.shellHook} )
    ( cd "$TMPDIR/second" && ${noBlue.shellHook} )
    ( ${noRed.shellHook} )

    commit_refused m.red
    commit_ok m.blue
    ( cd "$TMPDIR/second" && commit_refused s.blue && commit_ok s.red ) || exit 1

    # hk uninstall clears .git/config for every worktree; the next shell entry restores it
    # even though this worktree's record still matches.
    ( cd "$TMPDIR/second" && ${hk}/bin/hk uninstall >/dev/null 2>&1 )
    ( ${noRed.shellHook} )
    commit_refused n.red

    (
      cd "$TMPDIR/bare-shell"
      echo b >b.txt && git add b.txt
      ! git commit -qm b 2>"$TMPDIR/log" || die "a worktree without a dev shell committed"
      grep -q 'HK=0' "$TMPDIR/log" || { cat "$TMPDIR/log" >&2; die "no hint about HK=0"; }
      HK=0 git commit -qm b || die "HK=0 did not get past it"
    ) || exit 1
  '';

  worktree-add-succeeds = scenario "worktree-add-succeeds" ''
    ${withCheckout.shellHook}
    git config --local --get-all hook.hk-post-checkout.event | grep -qx post-checkout \
      || die "post-checkout is not registered, so this proves nothing"
    git worktree add -q "$TMPDIR/fresh" || die "git worktree add failed"
    cd "$TMPDIR/fresh"
    echo f >f.txt && git add f.txt
    ! git commit -qm f 2>/dev/null || die "the fresh worktree committed without a dev shell"
  '';

  # .git/config upkeep

  waits-for-config-lock = scenario "waits-for-config-lock" ''
    touch .git/config.lock
    ( sleep 2; rm .git/config.lock ) &
    ( ${noRed.shellHook} ) 2>/dev/null
    wait
    [ "$(recorded)" = ${noRed.runner} ] || die "gave up on a lock that was released"

    # A lock that stays put while switching to a config with an unregistered event: the
    # old record must go, so commits stop instead of running the previous config.
    touch .git/config.lock
    said=$( ( ${withCheckout.shellHook} ) 2>&1 )
    case $said in *"could not"*) ;; *) die "no complaint: $said" ;; esac
    [ -z "$(recorded)" ] || die "the previous record survived"
    rm .git/config.lock
    commit_refused y.txt

    ( ${withCheckout.shellHook} ) 2>/dev/null
    [ "$(recorded)" = ${withCheckout.runner} ] || die "no retry"
  '';

  registers-guarded-events = scenario "registers-guarded-events" ''
    ${noRed.shellHook}
    git config --local --get-regexp '^hook\.' | tee entries
    for event in ${lib.concatStringsSep " " guarded}; do
      grep -q "^hook.hk-$event.command .*run $event --from-hook" entries || die "no command for $event"
      grep -qx "hook.hk-$event.event $event" entries || die "no event for $event"
    done
    ! grep -q '${builtins.storeDir}' entries || die ".git/config names a store path"
    [ "$(recorded)" = ${noRed.runner} ] || die "runner not recorded"
    commit_refused x.red
    commit_ok x.txt
  '';

  reruns-only-on-change = scenario "reruns-only-on-change" ''
    ( ${noRed.shellHook} ) 2>/dev/null
    [ "$(recorded)" = ${noRed.runner} ] || die "nothing recorded"
    said=$( ( ${noRed.shellHook} ) 2>&1 )
    [ -z "$said" ] || die "an unchanged config spoke: $said"
    ( ${noBlue.shellHook} ) 2>/dev/null
    [ "$(recorded)" = ${noBlue.runner} ] || die "a changed config was not recorded"
    commit_refused x.blue
    commit_ok x.red
  '';

  takes-over-hk-install = scenario "takes-over-hk-install" ''
    for event in pre-commit post-rewrite; do
      git config --local "hook.hk-$event.command" "hk run $event --from-hook"
      git config --local "hook.hk-$event.event" "$event"
    done
    ${noRed.shellHook}
    git config --local --get-regexp '^hook\.hk-.*\.command$' | tee entries
    grep -q 'run post-rewrite --from-hook' entries || die "post-rewrite was dropped"
    ! grep -q '^[^ ]* hk run' entries || die "a plain hk command is left"
    commit_refused x.red
  '';

  clears-pre-commit-leftovers = scenario "clears-pre-commit-leftovers" ''
    printf '#!/bin/sh\nexec prek hook-impl --hook-type=pre-commit "$@"\n' >.git/hooks/pre-commit
    printf '#!/bin/sh\necho custom\n' >.git/hooks/post-merge
    chmod +x .git/hooks/pre-commit .git/hooks/post-merge
    git config --local core.hooksPath "$PWD/.git/hooks"
    ln -s ${sample}/fine.txt .pre-commit-config.yaml
    ln -s ${sample}/fine.txt .git/pre-commit-config.yaml

    # Entered from a subdirectory, as a subflake's shell is.
    mkdir sub
    ( cd sub && ${noRed.shellHook} )

    [ ! -e .git/hooks/pre-commit ] || die "the prek script is still there"
    [ -e .git/hooks/post-merge ] || die "a script prek did not write was deleted"
    ! git config --local --get core.hooksPath || die "core.hooksPath is still set"
    [ ! -L .pre-commit-config.yaml ] || die "the .pre-commit-config.yaml link is still there"
    [ ! -L .git/pre-commit-config.yaml ] || die "the GC root link in the git directory is still there"
    commit_refused x.red
  '';

  # Running hooks

  fixes-are-committed = scenario "fixes-are-committed" ''
    ${respace.shellHook}

    echo tabs >a.txt && git add a.txt
    git commit -qm a 2>"$TMPDIR/log" || { cat "$TMPDIR/log" >&2; die "the commit failed"; }
    [ "$(git show HEAD:a.txt)" = spaces ] || die "the fix is not in the commit"
    [ -z "$(git status --porcelain)" ] || { git status >&2; die "the fix is not staged"; }

    printf 'spaces\ntabs\n' >a.txt && git add a.txt
    printf 'spaces\ntabs\nnot staged\n' >a.txt
    git commit -qm b 2>"$TMPDIR/log" || { cat "$TMPDIR/log" >&2; die "the partly staged commit failed"; }
    [ "$(git show HEAD:a.txt)" = "$(printf 'spaces\nspaces')" ] || die "the partly staged fix is not in the commit"
    [ "$(cat a.txt)" = "$(printf 'spaces\nspaces\nnot staged')" ] || die "the unstaged line was lost"
    [ "$(git diff --name-only)" = a.txt ] && [ -z "$(git diff --cached --name-only)" ] \
      || die "the unstaged line was staged"
  '';

  empty-path = scenario "empty-path" ''
    ${noRed.shellHook}
    gitbin=$(command -v git)
    (
      PATH=
      echo ok >ok.txt && "$gitbin" add ok.txt
      "$gitbin" commit -qm ok || die "a clean commit failed with an empty PATH"
      echo red >no.txt && "$gitbin" add no.txt
      ! "$gitbin" commit -qm no 2>/dev/null || die "refused content got in with an empty PATH"
    ) || exit 1
  '';

  warns-about-old-git = scenario "warns-about-old-git" ''
    real=$(command -v git)
    mkdir "$TMPDIR/old"
    printf '#!/bin/sh\n[ "$1" = --version ] && { echo "git version 2.53.1"; exit; }\nexec %s "$@"\n' "$real" >"$TMPDIR/old/git"
    chmod +x "$TMPDIR/old/git"
    said=$( ( PATH=$TMPDIR/old:$PATH; ${noRed.shellHook} ) 2>&1 )
    case $said in *"2.53.1"*"2.54"*) ;; *) die "no warning for an old git: $said" ;; esac
    said=$( ( ${noRed.shellHook} ) 2>&1 )
    case $said in *warning*) die "warned about a current git: $said" ;; esac
  '';

  hk-zero-skips = scenario "hk-zero-skips" ''
    ${noRed.shellHook}
    echo red >x.txt && git add x.txt
    HK=0 git commit -qm red || die "HK=0 still ran the hooks"
  '';

  top-level-steps = scenario "top-level-steps" ''
    ${topLevel.shellHook}
    git config --local --get-all hook.hk-pre-commit.event | grep -qx pre-commit \
      || die "top-level steps did not register pre-commit"
    commit_refused x.red
  '';

  # Generated config and checks

  pkl-validates = scenario "pkl-validates" ''
    config=${
      (hooksFor {
        env.NOTE = "quote \" backslash \\ newline \n end";
        hooks.pre-commit.steps.my-step = {
          glob = [
            "*.a"
            "*.b"
          ];
          check = "true {{files}}";
          env.LEVEL = "2";
        };
        steps.plain.check = "true";
      }).configFile
    }
    cat "$config"
    HK_FILE=$config ${hk}/bin/hk validate || die "hk rejected the generated hk.pkl"
    grep -qF '["my-step"] {' "$config" || die "a step name is not a mapping key"
    grep -qF 'glob = List("*.a", "*.b")' "$config" || die "a list is not a List"
    grep -qx 'amends "hk:/Config.pkl"' "$config" || die "the config does not amend hk's own Config.pkl"
  '';

  own-pkl = scenario "own-pkl" ''
    cat ${ownPkl.configFile}
    ${ownPkl.shellHook}
    commit_refused x.red
    commit_refused x.blue
    # The builtin keeps its own glob, which takes JSON but not text.
    commit_refused green.json
    commit_ok green.txt
  '';

  check-mode-refuses = scenario "check-mode-refuses" ''
    echo red >x.txt && git add x.txt
    ! ${noRed.runner}/bin/hk run pre-commit --all --check || die "check mode let x.txt through"
  '';

  check-derivation = noRed.check;
}
# nixpkgs' hk predates `hk:`, so its Config.pkl comes from its source; the check lapses once
# nixpkgs catches up.
// lib.optionalAttrs (lib.versionOlder pkgs.hk.version "2.15.0") {
  older-hk-schema =
    let
      older = pkgs.hk;
      hooks = import ../lib/mk-repo-hooks.nix {
        inherit pkgs;
        hk = older;
        settings.steps.plain.check = "true";
      };
    in
    scenario "older-hk-schema" ''
      cat ${hooks.configFile}
      grep -qF 'amends "${older.src}/pkl/Config.pkl"' ${hooks.configFile} \
        || die "the config does not amend the Config.pkl of hk ${older.version}"
      HK_FILE=${hooks.configFile} ${older}/bin/hk validate || die "hk ${older.version} rejected its config"
    '';
}

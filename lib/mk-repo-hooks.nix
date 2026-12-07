{
  pkgs,
  hk,
  # The module the generated hk.pkl amends. By default it is the Config.pkl of `hk` itself.
  schema ? null,
  settings,
  # Git 2.54 or later. hk registers config-based hooks only with such a Git; with an older one
  # it writes a script into .git/hooks instead, which this module does not use.
  git ? pkgs.git,
  checkSrc ? null,
  checkHook ? "pre-commit",
  removePreCommitHooks ? true,
}:
let
  inherit (pkgs) lib;

  gitExe = "${git}/bin/git";

  # hk 2.15.0 and later serve their own modules under `hk:`, so the schema always matches
  # the binary; older ones only have it in their source tree.
  amends =
    if schema != null then
      let
        module = "${schema}";
      in
      # The generated hk.pkl lives in the store, so a relative module could never resolve.
      if builtins.match "(/|[A-Za-z][A-Za-z0-9+.-]*:).*" module != null then
        module
      else
        throw "repo-hooks: `schema` must be an absolute path or a URI such as hk:/Config.pkl, not ${module}"
    else if lib.versionAtLeast (hk.version or "0") "2.15.0" then
      "hk:/Config.pkl"
    else if hk ? src then
      "${hk.src}/pkl/Config.pkl"
    else
      throw "repo-hooks: cannot find the Config.pkl of ${hk.name or "this hk"}; set `schema`";

  configFile = pkgs.writeText "hk.pkl" (
    import ./render-pkl.nix { inherit lib; } {
      inherit settings;
      schema = amends;
    }
  );

  # `hk` reading this config unless the caller already chose one. hk runs every step through
  # `sh` looked up on PATH, which a hook started by a GUI client may lack; one is appended so
  # the caller's own tools still come first.
  runner = pkgs.writeShellScriptBin "hk" ''
    : "''${HK_FILE:=${configFile}}"
    export HK_FILE PATH=''${PATH:+$PATH:}${pkgs.bash}/bin
    exec ${hk}/bin/hk "$@"
  '';

  # hk sets up an HTTPS client whenever it loads a config, even one that fetches nothing, and
  # fails if the CA bundle is unreadable, as it is in the Linux build sandbox.
  sandboxed = {
    SSL_CERT_FILE = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
  };

  # The git events this config runs on, one per line. hk decides them (top-level `steps`
  # adds pre-commit, disabled hooks drop out), so ask it to install into a scratch repository
  # and read back what it registered.
  events = pkgs.runCommand "repo-hooks-events" sandboxed ''
    export HOME=$TMPDIR GIT_CONFIG_NOSYSTEM=1 NO_COLOR=1
    ${gitExe} init -q "$TMPDIR/scratch"
    cd "$TMPDIR/scratch"
    PATH=${git}/bin:$PATH ${runner}/bin/hk install --force-local >/dev/null
    ${gitExe} config --local --get-regexp '^hook\.hk-.*\.event$' >registered || true
    ${pkgs.gawk}/bin/awk '{ print $2 }' registered | sort -u >$out
    if [ ! -s $out ]; then
      echo "repo-hooks: hk registered no git events; the settings define no hook, or $(${gitExe} --version) is older than 2.54" >&2
      exit 1
    fi
  '';

  # The command every worktree shares through .git/config. It holds no store path: it starts
  # the runner the committing worktree recorded in its own git directory, so linked worktrees
  # on different branches each run their own config. Only git and shell builtins are used,
  # because IDEs and GUI clients start hooks with a bare PATH. With nothing recorded, the
  # hook fails, apart from post-* events, which cannot block anything and which
  # `git worktree add` fires before the new worktree has a dev shell.
  # `@EVENT@` stands for the event name. Git appends the hook's arguments to the command,
  # so it ends in a call that takes them.
  commandTemplate = lib.concatStrings [
    ''_repo_hooks() { [ "''${HK:-1}" = 0 ] && return 0; r=; ''
    ''f=$(git rev-parse --git-path repo-hooks-runner) && { IFS= read -r r <"$f" || [ -n "$r" ]; } 2>/dev/null; ''
    ''if [ -x "$r/bin/hk" ]; then exec "$r/bin/hk" run @EVENT@ --from-hook "$@"; fi; ''
    "case @EVENT@ in post-*) return 0 ;; esac; "
    ''echo "repo-hooks: this worktree has no hooks set up; enter its dev shell first, or run with HK=0 to skip them" >&2; return 1; }; ''
    "_repo_hooks"
  ];

  shellHook = ''
    _rh_git=${gitExe}
    _rh_template=${lib.escapeShellArg commandTemplate}

    _rh_command() {
      printf '%s' "''${_rh_template//@EVENT@/$1}"
    }

    ${lib.optionalString removePreCommitHooks ''
      # git-hooks.nix installs pre-commit or prek scripts into the shared hooks directory,
      # points core.hooksPath at it, and links its config into each worktree as
      # .pre-commit-config.yaml and into the common git directory as a GC root, which the
      # scripts read. Git would run those scripts next to the config-based hooks.
      _rh_drop_pre_commit() {
        _rh_common=$("$_rh_git" rev-parse --path-format=absolute --git-common-dir)
        _rh_hooks=$_rh_common/hooks
        case $("$_rh_git" config --local --get core.hooksPath) in
          "$_rh_hooks" | .git/hooks) "$_rh_git" config --local --unset core.hooksPath || true ;;
        esac
        for _rh_file in "$_rh_hooks"/*; do
          if [ -f "$_rh_file" ] && grep -q 'hook-impl' "$_rh_file"; then rm -f "$_rh_file"; fi
        done
        _rh_top=$("$_rh_git" rev-parse --show-toplevel)
        for _rh_file in "$_rh_top/.pre-commit-config.yaml" "$_rh_common/pre-commit-config.yaml"; do
          if [ -L "$_rh_file" ]; then
            case $(readlink "$_rh_file") in
              ${builtins.storeDir}/*) rm -f "$_rh_file" ;;
            esac
          fi
        done
      }
    ''}

    # Whether .git/config already holds the right command and event for every event of this
    # config, and nothing but repo-hooks commands under hook.hk-*.
    _rh_in_place() {
      while read -r _rh_event; do
        [ "$("$_rh_git" config --local --get "hook.hk-$_rh_event.command")" = "$(_rh_command "$_rh_event")" ] || return 1
        [ "$("$_rh_git" config --local --get-all "hook.hk-$_rh_event.event")" = "$_rh_event" ] || return 1
      done <${events}
      for _rh_key in $("$_rh_git" config --local --name-only --get-regexp '^hook\.hk-.*\.command$'); do
        _rh_event=''${_rh_key#hook.hk-}
        _rh_event=''${_rh_event%.command}
        [ "$("$_rh_git" config --local --get "$_rh_key")" = "$(_rh_command "$_rh_event")" ] || return 1
      done
    }

    _rh_set_up() {
      # Other worktrees' events, and hk entries written by `hk install`, stay registered but
      # go through the shared command; hk ignores an event its config has no hook for.
      for _rh_key in $("$_rh_git" config --local --name-only --get-regexp '^hook\.hk-.*\.command$'); do
        _rh_event=''${_rh_key#hook.hk-}
        _rh_event=''${_rh_event%.command}
        "$_rh_git" config --local "$_rh_key" "$(_rh_command "$_rh_event")" || true
      done
      # Git aborts every hook, HK=0 included, while one has an event and no command, so the
      # event is written second.
      while read -r _rh_event; do
        "$_rh_git" config --local "hook.hk-$_rh_event.command" "$(_rh_command "$_rh_event")" \
          && "$_rh_git" config --local --replace-all "hook.hk-$_rh_event.event" "$_rh_event" \
          || true
      done <${events}
    }

    if _rh_record=$("$_rh_git" rev-parse --git-path repo-hooks-runner 2>/dev/null); then
      ${lib.optionalString removePreCommitHooks "_rh_drop_pre_commit"}
      if [ "$(cat "$_rh_record" 2>/dev/null)" != ${runner} ] || ! _rh_in_place; then
        # Another worktree's shell may hold .git/config's lock, which git does not wait for.
        # All worktrees write the same values, so trying again shortly is enough.
        for _rh_try in 1 2 3 4 5; do
          _rh_in_place && break
          [ "$_rh_try" = 1 ] || sleep 1
          _rh_set_up
        done
        if _rh_in_place; then
          echo ${runner} >"$_rh_record"
          echo "repo-hooks: git hooks set up" >&2
        else
          # Keeping an older runner recorded would run that config; with none, the hooks
          # refuse to run until this succeeds.
          rm -f "$_rh_record"
          echo "repo-hooks: could not update .git/config; enter the dev shell again to retry" >&2
        fi
      fi
      # The record names the runner only as text, so it gets a GC root of its own, as
      # git-hooks.nix gave its config; otherwise a collection leaves commits refused.
      if [ "$(cat "$_rh_record" 2>/dev/null)" = ${runner} ] && command -v nix-store >/dev/null; then
        nix-store --add-root "$_rh_record-root" --indirect --realise ${runner} >/dev/null 2>&1 || true
      fi
    fi

    # Git runs config-based hooks only from 2.54, and an older one skips them without a
    # word. The Git that commits is the caller's, which this shell cannot replace.
    _rh_version=$(command git --version 2>/dev/null) && _rh_version=''${_rh_version#git version }
    IFS=. read -r _rh_major _rh_minor _ <<<"''${_rh_version:-}"
    if [ "''${_rh_major:-2}" -eq 2 ] 2>/dev/null && [ "''${_rh_minor:-54}" -lt 54 ] 2>/dev/null; then
      echo "repo-hooks: warning: git on PATH is $_rh_version, which skips these hooks; they need Git 2.54 or later" >&2
    fi
    unset -f _rh_command _rh_drop_pre_commit _rh_in_place _rh_set_up
    unset _rh_git _rh_template _rh_record _rh_try _rh_key _rh_event _rh_common _rh_hooks _rh_file
    unset _rh_top _rh_version _rh_major _rh_minor
  '';

  # The hook in check mode over every file of `checkSrc`. Checkers such as
  # `treefmt --fail-on-change` still write while checking, so they get a writable copy.
  check = pkgs.runCommand "repo-hooks-check" sandboxed ''
    export HOME=$TMPDIR GIT_CONFIG_NOSYSTEM=1 NO_COLOR=1
    export GIT_DIR=$TMPDIR/repo.git GIT_WORK_TREE=$TMPDIR/tree PATH=${git}/bin:$PATH
    cp -R --no-preserve=mode ${checkSrc} "$GIT_WORK_TREE"
    cd "$GIT_WORK_TREE"
    git init -q
    git add --all
    ${runner}/bin/hk run ${lib.escapeShellArg checkHook} --all --check
    touch $out
  '';
in
{
  inherit configFile runner shellHook;
}
// lib.optionalAttrs (checkSrc != null) { inherit check; }

# nixpkgs' hk recipe applied to an hk source tree, so hk can follow jdx/hk directly. The
# recipe carries the build fixes upstream's own default.nix lacks for current nixpkgs.
{ pkgs, src }:
pkgs.hk.overrideAttrs {
  inherit src;
  inherit ((builtins.fromTOML (builtins.readFile "${src}/Cargo.toml")).package) version;
  cargoDeps = pkgs.rustPlatform.importCargoLock { lockFile = "${src}/Cargo.lock"; };
}

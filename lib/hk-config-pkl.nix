# The Config.pkl that belongs to an hk package. hk 2.15.0 and later serve their own modules
# under `hk:`, so the schema always matches the binary; older ones only have it in their
# source tree.
{ lib }:
hk:
if lib.versionAtLeast (hk.version or "0") "2.15.0" then
  "hk:/Config.pkl"
else if hk ? src then
  "${hk.src}/pkl/Config.pkl"
else
  throw "repo-hooks: cannot find the Config.pkl of ${hk.name or "this hk"}; set `amends`"

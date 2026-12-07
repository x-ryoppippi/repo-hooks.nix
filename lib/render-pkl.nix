{ lib }:
let
  # Properties Config.pkl declares as `Mapping<String, …>`. Their attribute names are keys,
  # written `["key"]`; every other attribute name is a property.
  keyedProperties = [
    "env"
    "files"
    "hooks"
    "steps"
    "tests"
    "write"
  ];

  quote =
    s: "\"${lib.replaceStrings [ "\\" "\"" "\n" "\r" "\t" ] [ "\\\\" "\\\"" "\\n" "\\r" "\\t" ] s}\"";

  property = name: if builtins.match "[A-Za-z_][A-Za-z0-9_]*" name != null then name else "`${name}`";

  value =
    v:
    if v == null then
      "null"
    else if builtins.isBool v then
      lib.boolToString v
    else if builtins.isInt v || builtins.isFloat v then
      toString v
    else if builtins.isString v || builtins.isPath v then
      quote (toString v)
    else if builtins.isList v then
      "List(${lib.concatMapStringsSep ", " value v})"
    else
      throw "repo-hooks: no Pkl form for a ${builtins.typeOf v}";

  # One line per attribute; nested attribute sets become amended objects.
  lines =
    keyed: attrs:
    lib.concatLists (
      lib.mapAttrsToList (
        name: v:
        let
          lhs = if keyed then "[${quote name}]" else property name;
          inner = map (line: "  ${line}") (lines (!keyed && lib.elem name keyedProperties) v);
        in
        if !builtins.isAttrs v then
          [ "${lhs} = ${value v}" ]
        else if inner == [ ] then
          [ "${lhs} {}" ]
        else
          [ "${lhs} {" ] ++ inner ++ [ "}" ]
      ) attrs
    );
in
{
  amends,
  settings,
}:
lib.concatLines (
  [
    "amends ${quote (toString amends)}"
    ""
  ]
  ++ lines false settings
)

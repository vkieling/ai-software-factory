# Agent install helpers, shared by prepare.sh and eval-prepare.sh. Owner: factory-runner.
#
# exclude_factory_paths <repo-dir> [paths...]
#   Adds .factory/ and the given paths to the repo's .git/info/exclude (idempotent, never committed).
# install_agent <factory-dir> <workspace>
#   Snapshots <factory>/instructions/ into <ws>/.factory/agent/ (loaded by lib/agent.sh, e.g.
#   OPENCODE_CONFIG_DIR=.factory/agent/opencode), copies .factory/spec.yaml next to it and writes
#   .factory/agent.env with AGENT_PATH = <factory>/bin:$PATH (factory-check for the agent).
#   Nothing is copied into the product repos.
# fill_default_kind <spec-file>
#   A spec without `kind:` gets `kind: $FACTORY_DEFAULT_KIND` + `kind_source: default` appended.
#   Returns 1 when kind is missing and FACTORY_DEFAULT_KIND is unset.

exclude_factory_paths() {
  local repo="$1" ex p
  shift
  ex="$(git -C "$repo" rev-parse --git-path info/exclude)"
  case "$ex" in /*) ;; *) ex="$repo/$ex" ;; esac
  mkdir -p "$(dirname "$ex")"; touch "$ex"
  for p in .factory/ "$@"; do [ -n "$p" ] || continue; grep -qxF "$p" "$ex" || echo "$p" >>"$ex"; done
}

install_agent() {
  local fd="$1" ws="$2"
  rm -rf "$ws/.factory/agent"; mkdir -p "$ws/.factory/agent"
  if [ -d "$fd/instructions" ]; then cp -R "$fd/instructions/." "$ws/.factory/agent/"; fi
  cp "$ws/.factory/spec.yaml" "$ws/.factory/agent/spec.yaml" 2>/dev/null || true
  printf 'AGENT_PATH=%q\n' "$fd/bin:$PATH" >"$ws/.factory/agent.env"
}

fill_default_kind() {
  local f="$1"
  grep -q '^kind:[[:space:]]*[A-Za-z]' "$f" && return 0
  [ -n "${FACTORY_DEFAULT_KIND:-}" ] || return 1
  [ -z "$(tail -c1 "$f")" ] || echo >>"$f"
  grep -v '^kind:' "$f" >"$f.tmp" || true
  mv "$f.tmp" "$f"
  printf 'kind: %s\nkind_source: default\n' "$FACTORY_DEFAULT_KIND" >>"$f"
}

# herdrtool's shared part: its names and paths, the config, and the targets
# the config describes. bin/herdrtool sources it, and so does
# lib/ctl-worker.zsh. It defines things and does nothing.

TOOL=herdrtool
HERDR=${HERDRTOOL_HERDR:-herdr-app}
HC=${HERDRTOOL_HC:-hc}
CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}/$TOOL
USER_CONFIG=${HERDRTOOL_CONFIG:-$CONFIG_HOME/config.yaml}
SPACES_DIR=${HERDRTOOL_SPACES:-$CONFIG_HOME/spaces}
# A project's config folder, and the suffix of every config file but config.yaml.
CFG_DIR=.$TOOL
CFG_EXT=.$TOOL

die() { print -ru2 -- "$TOOL: $*"; exit 1; }

expand_home() { print -r -- ${1/#\~/$HOME}; }
tilde_home() { [[ $1 == $HOME || $1 == $HOME/* ]] && print -r -- "~${1#$HOME}" || print -r -- $1; }

# Words as a JSON array; built here, as jq --args reads a leading - as its own option.
json_words() { (( $# )) || { print -r -- '[]'; return; }; print -rl -- "$@" | jq -R . | jq -sc .; }

# --- targets -----------------------------------------------------------------
# load_target sets T_KIND (project|space), T_ROOT (the root, as a path here),
# T_FILES (the layers over the user's config) and T_FILE (the spaces/ file).

typeset -g T_KIND T_ROOT T_FILE
typeset -ga T_FILES

# The spaces/ file for a space name: the file of that basename, else the one whose space: says it.
space_file() {
  local want=$1 f
  [[ -f $SPACES_DIR/$want$CFG_EXT ]] && { print -r -- $SPACES_DIR/$want$CFG_EXT; return; }
  for f in $SPACES_DIR/*${CFG_EXT}(N); do
    [[ $(yq -r '.space // ""' $f) == $want ]] && { print -r -- $f; return; }
  done
  return 1
}

load_project() {
  local dir=$1 f
  T_KIND=project T_ROOT=${dir:A} T_FILE= T_FILES=()
  for f in $T_ROOT/$CFG_DIR/dft$CFG_EXT $T_ROOT/$CFG_DIR/$USER$CFG_EXT; do
    [[ -f $f ]] && T_FILES+=$f
  done
  return 0
}

load_space() {
  local f=$1
  T_KIND=space T_FILE=$f T_FILES=($f)
  T_ROOT=$(expand_home "$(yq -r '.folder // "~"' $f)")
}

load_target() {
  local arg=${1:-} dir f
  if [[ -z $arg ]]; then
    dir=$PWD
    while [[ $dir != / ]]; do
      [[ -d $dir/$CFG_DIR ]] && { load_project $dir; return; }
      dir=${dir:h}
    done
    die "no $CFG_DIR/ here or above $PWD ($TOOL cfg init makes one)"
  fi
  if [[ -d $arg ]]; then
    [[ -d $arg/$CFG_DIR ]] || die "no $CFG_DIR/ in $arg"
    load_project $arg
    return
  fi
  f=$(space_file $arg) || die "$arg is neither a project folder nor a space in ${SPACES_DIR/#$HOME/~}"
  load_space $f
}

# Every configured target, one per line: project:<dir> or space:<file>.
all_targets() {
  local cfg root dir f
  local -a roots seen
  cfg=$(config_json)
  roots=(${(f)"$(jq -r '.roots // [] | .[]' <<<$cfg)"})
  for root in $roots; do
    root=$(expand_home $root)
    for dir in $root(N/) $root/*(N/); do
      [[ -d $dir/$CFG_DIR ]] || continue
      (( ${seen[(Ie)$dir]} )) && continue
      seen+=$dir
      print -r -- "project:$dir"
    done
  done
  for f in $SPACES_DIR/*${CFG_EXT}(N); do
    print -r -- "space:$f"
  done
}

load_listed() {
  case $1 in
    project:*) load_project ${1#project:} ;;
    space:*)   load_space ${1#space:} ;;
  esac
}

# --- config ------------------------------------------------------------------

# The resolved config for the loaded target, as JSON (only the user's when none is loaded).
config_json() {
  local -a files
  [[ -f $USER_CONFIG ]] && files+=$USER_CONFIG
  files+=($T_FILES)
  if (( ! $#files )); then
    print -r -- '{}'
    return
  fi
  yq eval-all -o=json '. as $layer ireduce ({}; . * $layer)' $files
}

space_name() {
  local cfg=$1 name
  name=$(jq -r '.space // empty' <<<$cfg)
  print -r -- ${name:-${(L)T_ROOT:t}}
}

# The roles roles_cmd prints, roles_order first.
roles_list() {
  local cfg=$1 cmd role
  local -a printed order roles
  cmd=$(jq -r '.roles_cmd // empty' <<<$cfg)
  [[ -n $cmd ]] || return 0
  [[ -d $T_ROOT ]] || return 0
  printed=(${(f)"$(cd $T_ROOT && zsh -c $cmd)"}) || die "roles_cmd failed in $T_ROOT: $cmd"
  printed=(${printed//[[:space:]]/})
  printed=(${printed:#})
  order=(${(f)"$(jq -r '.roles_order // [] | .[]' <<<$cfg)"})
  for role in $order; do
    (( ${printed[(Ie)$role]} )) && roles+=$role
  done
  for role in $printed; do
    (( ${roles[(Ie)$role]} )) || roles+=$role
  done
  (( $#roles )) && print -rl -- $roles
  return 0
}

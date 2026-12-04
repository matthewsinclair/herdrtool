# herdrtool's shared part: its names and paths, the config, and the targets
# the config describes. bin/herdrtool sources it, and so does
# lib/ctl-worker.zsh. It defines things and does nothing.
#
# A read that fails stops herdrtool. So each command substitution is an
# assignment on its own line, where err_return sees its status: a `for` word
# list, a nested $(...) and a `local x=$(...)` each lose it.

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

# usage_error <usage function> <who> [message]: a usage error, on stderr, and
# exit 2. A message names the fault and where the usage is. With none (no
# verb, command or recipe at all), the usage itself is printed.
usage_error() {
  local fn=$1 who=$2
  shift 2
  if (( $# )); then
    print -ru2 -- "$who: $*"
    print -ru2 -- "($who --help shows the usage)"
  else
    $fn >&2
  fi
  exit 2
}

expand_home() { print -r -- ${1/#\~/$HOME}; }

# tilde_home <path> [home]: the path in ~ form when it is the home folder or
# under it. The home is $HOME, unless another machine's home is given.
tilde_home() {
  local p=$1 h=${2:-$HOME}
  if [[ $p == $h || $p == $h/* ]]; then
    print -r -- "~${p#$h}"
  else
    print -r -- $p
  fi
}

# Words as a JSON array; built here, as jq --args reads a leading - as its own option.
json_words() { (( $# )) || { print -r -- '[]'; return; }; print -rl -- "$@" | jq -R . | jq -sc .; }

# --- targets -----------------------------------------------------------------
# load_target sets T_KIND (project|space), T_ROOT (the root, as a path here),
# T_FILES (the layers over the user's config) and T_FILE (the spaces/ file).

typeset -g T_KIND T_ROOT T_FILE
typeset -ga T_FILES

# The spaces/ file for a space name: the file of that basename, else the one
# whose space: says it, else nothing. A file that yq cannot read stops it.
space_file() {
  local want=$1 f s
  if [[ -f $SPACES_DIR/$want$CFG_EXT ]]; then
    print -r -- $SPACES_DIR/$want$CFG_EXT
    return 0
  fi
  for f in $SPACES_DIR/*${CFG_EXT}(N); do
    s=$(yq -r '.space // ""' $f) || die "cannot read $(tilde_home $f)"
    if [[ $s == $want ]]; then
      print -r -- $f
      return 0
    fi
  done
  return 0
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
  local f=$1 folder
  folder=$(yq -r '.folder // "~"' $f) || die "cannot read $(tilde_home $f)"
  T_KIND=space T_FILE=$f T_FILES=($f)
  T_ROOT=$(expand_home $folder)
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
  f=$(space_file $arg)
  [[ -n $f ]] || die "$arg is neither a project folder nor a space in $(tilde_home $SPACES_DIR)"
  load_space $f
}

# Every configured target, one per line: project:<dir> or space:<file>. The
# roots come from the user's config alone, whatever target is loaded.
all_targets() {
  local cfg roots_text root dir f
  local -a seen
  cfg=$(config_json)
  roots_text=$(jq -r '.roots // [] | .[]' <<<$cfg) || die "config.yaml: roots must be a list of folders"
  for root in ${(f)roots_text}; do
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

# config_json [layer...]: the user's config with each layer over it, as JSON;
# lists are replaced whole. A caller with a loaded target passes $T_FILES.
config_json() {
  local -a files
  [[ -f $USER_CONFIG ]] && files+=$USER_CONFIG
  files+=("$@")
  if (( ! $#files )); then
    print -r -- '{}'
    return
  fi
  yq eval-all -o=json '. as $layer ireduce ({}; . * $layer)' $files || die "cannot read the config in ${(j:, :)files}"
}

space_name() {
  local cfg=$1 name
  name=$(jq -r '.space // empty' <<<$cfg)
  print -r -- ${name:-${(L)T_ROOT:t}}
}

# The roles roles_cmd prints, roles_order first. A roles_cmd that fails stops it.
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

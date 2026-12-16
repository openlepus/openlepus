# Keep the previous device and its card together if replacing any output
# fails. The caller stages on the same filesystem and removes the stage.
publish_outputs() (
  local stage=$1 out=$2 item
  shift 2
  local -a outputs=("$@")
  rollback() {
    for item in "${outputs[@]}"; do
      if [[ ! -e $stage/$item ]]; then
        mv -T "$out/$item" "$stage/$item"
      fi
      if [[ -e $stage/previous-$item || -L $stage/previous-$item ]]; then
        mv -T "$stage/previous-$item" "$out/$item"
      fi
    done
  }
  for item in "${outputs[@]}"; do
    [[ -e $stage/$item ]] || return 1
  done
  trap rollback EXIT
  for item in "${outputs[@]}"; do
    if [[ -e $out/$item || -L $out/$item ]]; then
      mv -T "$out/$item" "$stage/previous-$item"
    fi
    mv -T "$stage/$item" "$out/$item"
  done
  trap - EXIT
)

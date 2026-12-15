# Source from the repository root. Keep child tools on the same absolute
# path even when a build changes its working directory.
build_dir=${OPENLEPUS_BUILD_DIR:-_build}
case "$build_dir" in
  /*) ;;
  *) build_dir=$PWD/$build_dir ;;
esac
export OPENLEPUS_BUILD_DIR="$build_dir"

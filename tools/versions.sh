# Shared Linux build inputs. Source this file from Bash.
readonly UBUNTU_VERSION=26.04
readonly UBUNTU_CACHE_TAG="ubuntu${UBUNTU_VERSION%%.*}"
readonly ALPINE_VERSION=3.23
readonly LLVM_MAJOR=21
readonly LLVM_BIN="/usr/lib/llvm-$LLVM_MAJOR/bin"
readonly -a LLVM_PACKAGES=("clang-$LLVM_MAJOR" "lld-$LLVM_MAJOR" "llvm-$LLVM_MAJOR")

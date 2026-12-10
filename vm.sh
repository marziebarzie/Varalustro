#!/usr/bin/env bash
# Copy this folder to the build VM, run a command there, and copy results back.
# Usage: ./vm.sh "<command>"     e.g.  ./vm.sh "./run_test.sh --sim"
#        ./vm.sh --pull <path>   fetch a git-ignored file or folder from the VM
set -euo pipefail
cd "$(dirname "$0")"

[ -f vm.env ] || { echo "Missing vm.env. Run: cp vm.env.example vm.env, then set VM_HOST." >&2; exit 2; }
. ./vm.env
: "${VM_HOST:?Set VM_HOST in vm.env, e.g. VM_HOST=fog@1.2.3.4}"
[ $# -gt 0 ] || { echo "Usage: ./vm.sh \"<command>\"  |  ./vm.sh --pull <path>" >&2; exit 2; }
for tool in ssh rsync; do
    command -v "$tool" >/dev/null || { echo "'$tool' is not installed on this machine. Install it (Debian/Ubuntu: sudo apt install $tool) and run again." >&2; exit 2; }
done

# vm.env holds the VM's address; it must stay out of the repository.
# In a git repository ask git itself, so an existing project's own pattern
# (/vm.env, *.env) counts and a later '!vm.env' does not slip through.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git check-ignore -q --no-index vm.env
else
    grep -qxF vm.env .gitignore 2>/dev/null
fi || {
    echo "vm.env is not git-ignored. Add the line 'vm.env' to .gitignore (append, never replace it)." >&2
    exit 2
}

# The app lands in ~/apps/<this folder's name> on the VM. Characters outside
# letters, digits, dot, dash and underscore become "_", so the remote path
# never needs quoting (rsync versions disagree on how to quote it).
NAME=$(basename "$PWD")
APP="apps/${NAME//[^A-Za-z0-9._-]/_}"
NC="${VM_NIOBIUM_CLIENT_DIR:-\$HOME/niobium-client}"

# Files matched by .gitignore (build output, keys, ciphertexts) are never
# copied in either direction and persist on the VM; --pull fetches one of them.
if [ "$1" = "--pull" ]; then
    [ $# -eq 2 ] || { echo "Usage: ./vm.sh --pull <path>" >&2; exit 2; }
    P="${2%/}"
    set -o pipefail
    ssh "$VM_HOST" "cd $APP && tar -czf - -- $(printf %q "$P")" | tar -xzf -
    exit
fi

# A top-level niobium-client/ (a vendored copy or submodule) never travels:
# the VM's own prebuilt client is the only one used there.
SYNC=(rsync -az --exclude .git --exclude .claude --exclude .agents --exclude .venv
      --exclude vm.env --exclude /niobium-client/ --exclude-from=.gitignore)
# Optional .vmignore: more paths that never travel in either direction, for
# things git tracks but the VM does not need (large data, binaries built for
# this machine). Same syntax as the simple patterns in .gitignore.
[ -f .vmignore ] && SYNC+=(--exclude-from=.vmignore)

# 1. Copy source to the VM. Anything there that is neither in this folder nor
#    git-ignored is deleted, so the VM mirrors this folder.
ssh "$VM_HOST" "mkdir -p $APP"
"${SYNC[@]}" --delete ./ "$VM_HOST:$APP/"

# 2. Run the command there against the VM's niobium-client build. The exports
#    let cmake's find_package and local simulator replay find that build
#    without any path being passed from this machine.
rc=0
ssh "$VM_HOST" "cd $APP && \
  export NIOBIUM_CLIENT_DIR=$NC PATH=\$HOME/.local/bin:\$PATH && \
  export CMAKE_PREFIX_PATH=\$NIOBIUM_CLIENT_DIR/vendor/lib/niobium-client:\$NIOBIUM_CLIENT_DIR/vendor/lib/openfhe && \
  export NBCC_FHETCH_SIM=\$NIOBIUM_CLIENT_DIR/vendor/lib/niobium-client/bin/fhetch_sim && \
  bash -c $(printf %q "$*")" || rc=$?

# 3. Copy back files the command created or changed. Never deletes here, and
#    never overwrites a file edited on this machine while the command ran.
"${SYNC[@]}" -u "$VM_HOST:$APP/" ./ || echo "vm.sh: copying results back from the VM failed" >&2

exit "$rc"

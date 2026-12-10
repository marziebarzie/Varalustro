# Copy this folder to the build VM, run a command there, and copy results back.
# Windows counterpart of vm.sh. It needs only what Windows 10/11 already has
# (PowerShell, ssh, scp, tar); git is used when present. Run it through vm.cmd:
#   .\vm.cmd "<command>"     e.g.  .\vm.cmd "./run_test.sh --sim"
#   .\vm.cmd --pull <path>   fetch a git-ignored file or folder from the VM
# Windows has no rsync, so the folder travels as an archive and the VM's own
# rsync applies it there with the same rules vm.sh uses.

$ErrorActionPreference = 'Continue'
Set-Location -LiteralPath $PSScriptRoot
[Console]::OutputEncoding = [Text.Encoding]::UTF8

function Fail([string]$Message, [int]$Code = 2) {
    [Console]::Error.WriteLine($Message)
    exit $Code
}
function ToBase64([string]$Text) {
    [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Text))
}

if (-not (Test-Path -LiteralPath 'vm.env')) {
    Fail 'Missing vm.env. Copy vm.env.example to vm.env, then set VM_HOST.'
}
$vmHost = $null
foreach ($line in Get-Content -LiteralPath 'vm.env') {
    if ($line -match '^\s*VM_HOST\s*=\s*["'']?([^"''\s]+)["'']?\s*$') { $vmHost = $Matches[1] }
}
if (-not $vmHost) { Fail 'Set VM_HOST in vm.env, e.g. VM_HOST=fog@1.2.3.4' }
if ($args.Count -eq 0) { Fail 'Usage: .\vm.cmd "<command>"  |  .\vm.cmd --pull <path>' }

foreach ($tool in 'ssh', 'scp') {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        Fail "'$tool' was not found. Windows 10 and 11 include it as the optional feature 'OpenSSH Client'."
    }
}
# Prefer the tar that ships with Windows over one a Git Bash session may put first.
$tar = 'tar'
if ($env:SystemRoot) {
    $winTar = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (Test-Path -LiteralPath $winTar) { $tar = $winTar }
}
if (-not (Get-Command $tar -ErrorAction SilentlyContinue)) { Fail "'tar' was not found." }

# vm.env holds the VM's address; it must stay out of the repository.
$inRepo = $false
if (Get-Command git -ErrorAction SilentlyContinue) {
    git rev-parse --is-inside-work-tree 2>$null | Out-Null
    $inRepo = ($LASTEXITCODE -eq 0)
}
if ($inRepo) {
    git check-ignore -q --no-index vm.env 2>$null
    $ignored = ($LASTEXITCODE -eq 0)
} else {
    $ignored = (Test-Path -LiteralPath '.gitignore') -and ((Get-Content -LiteralPath '.gitignore') -contains 'vm.env')
}
if (-not $ignored) {
    Fail "vm.env is not git-ignored. Add the line 'vm.env' to .gitignore (append, never replace it)."
}

# The app lands in ~/apps/<this folder's name> on the VM, with characters
# outside letters, digits, dot, dash and underscore replaced by "_".
$name = Split-Path -Leaf (Get-Location).Path
$safe = $name -replace '[^A-Za-z0-9._-]', '_'
$remoteScript = ".vmstage-$safe.sh"
$remoteUp = ".vmstage-$safe.up.tgz"
$remoteDown = ".vmstage-$safe.down.tgz"

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('vm-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$utf8 = New-Object Text.UTF8Encoding $false

# These helpers leave their exit code in $script:code. They must not return a
# value: a function's return value would swallow the command's output.

# Runs a bash script on the VM. It is sent base64-encoded so that nothing in
# it has to survive Windows command-line quoting.
function Invoke-Remote([string]$Script) {
    $b64 = ToBase64 ($Script -replace "`r", '')
    & ssh $vmHost "echo $b64 | base64 -d > $remoteScript && bash $remoteScript" | Out-Host
    $script:code = $LASTEXITCODE
}
# scp is run from the temp folder with bare file names: a drive letter such as
# C: in a path would be read as a host name.
function Copy-ToVm([string]$File, [string]$Remote) {
    Push-Location -LiteralPath $tmp
    & scp -q $File "${vmHost}:$Remote" | Out-Host
    $script:code = $LASTEXITCODE
    Pop-Location
}
function Copy-FromVm([string]$Remote, [string]$File) {
    Push-Location -LiteralPath $tmp
    & scp -q "${vmHost}:$Remote" $File | Out-Host
    $script:code = $LASTEXITCODE
    Pop-Location
}

$rc = 0
$script:code = 0
try {
    if ($args[0] -eq '--pull') {
        # Files matched by .gitignore (build output, keys, ciphertexts) are never
        # copied in either direction and persist on the VM; --pull fetches one.
        if ($args.Count -ne 2) { Fail 'Usage: .\vm.cmd --pull <path>' }
        $path = ($args[1] -replace '\\', '/').TrimEnd('/')
        $script = @'
P=$(printf %s '__PATH__' | base64 -d)
cd "$HOME/apps/__SAFE__" || { echo "vm: no such app folder on the VM" >&2; exit 97; }
[ -e "$P" ] || { echo "vm: not found on the VM: $P" >&2; exit 1; }
tar -czf "$HOME/__DOWN__" -- "$P"
'@
        $script = $script.Replace('__SAFE__', $safe).Replace('__PATH__', (ToBase64 $path)).Replace('__DOWN__', $remoteDown)
        Invoke-Remote $script
        $rc = $script:code
        if ($rc -eq 0) {
            Copy-FromVm $remoteDown 'down.tgz'
            if ($script:code -ne 0) { Fail 'vm: copying from the VM failed' 97 }
            & $tar -xzf (Join-Path $tmp 'down.tgz')
            $rc = $LASTEXITCODE
        }
    } else {
        $command = $args -join ' '

        # 1. Pack the source. With git, exactly the files that are not
        #    git-ignored; without it, everything (the VM filters it again).
        $up = Join-Path $tmp 'up.tgz'
        if ($inRepo) {
            $skip = '^(niobium-client|\.claude|\.agents|\.venv|\.git)(/|$)'
            $files = @(git -c core.quotepath=off ls-files -co --exclude-standard |
                Where-Object { $_ -and ($_ -notmatch $skip) -and ($_ -ne 'vm.env') -and (Test-Path -LiteralPath $_) })
            if ($files.Count -eq 0) { Fail 'vm: nothing to copy to the VM' }
            $list = Join-Path $tmp 'files.txt'
            [IO.File]::WriteAllText($list, (($files -join "`n") + "`n"), $utf8)
            & $tar -czf $up -T $list
        } else {
            & $tar -czf $up --exclude .git --exclude .claude --exclude .agents --exclude .venv --exclude vm.env --exclude ./niobium-client .
        }
        if ($LASTEXITCODE -ne 0) { Fail 'vm: packing the folder failed' 97 }
        Copy-ToVm 'up.tgz' $remoteUp
        if ($script:code -ne 0) { Fail 'vm: copying to the VM failed' 97 }

        # 2. On the VM: mirror the upload into the app folder (anything there
        #    that is neither in this folder nor git-ignored is deleted), run the
        #    command against the VM's niobium-client build, and pack the files
        #    the command created or changed.
        $script = @'
set -u
CMD=$(printf %s '__CMD__' | base64 -d)
APP="$HOME/apps/__SAFE__"
STAGE="$HOME/.vmstage-__SAFE__.d"
RET="$HOME/.vmstage-__SAFE__.ret"
UP="$HOME/__UP__"
DOWN="$HOME/__DOWN__"
rm -rf "$STAGE" "$RET" "$DOWN"
mkdir -p "$STAGE" "$RET" "$APP"
tar -xzf "$UP" -C "$STAGE" || { echo "vm: could not unpack the upload" >&2; exit 97; }
rm -f "$UP"

# Files from Windows carry no executable bit and may have CRLF line endings;
# repair scripts and makefiles, keeping their timestamps.
find "$STAGE" -type f -print0 | while IFS= read -r -d '' f; do
    script=0
    case "$f" in
        *.sh) script=1 ;;
        *) [ "$(head -c 2 "$f" 2>/dev/null | tr -d '\0')" = '#!' ] && script=1 ;;
    esac
    case "$f" in
        *.sh|*.mk|*/Makefile|*/makefile|*/GNUmakefile) text=1 ;;
        *) text=$script ;;
    esac
    if [ "$text" = 1 ] && grep -q $'\r' "$f"; then
        ts=$(stat -c %Y "$f"); sed -i 's/\r$//' "$f"; touch -d "@$ts" "$f"
    fi
    [ "$script" = 1 ] && chmod +x "$f"
done

EX=(--exclude .git --exclude .claude --exclude .agents --exclude .venv --exclude vm.env --exclude /niobium-client/)
[ -f "$STAGE/.gitignore" ] && EX+=(--exclude-from="$STAGE/.gitignore")
[ -f "$STAGE/.vmignore" ] && EX+=(--exclude-from="$STAGE/.vmignore")
rsync -a --delete "${EX[@]}" "$STAGE/" "$APP/" || { echo "vm: updating the app folder failed" >&2; exit 97; }

cd "$APP" || exit 97
export NIOBIUM_CLIENT_DIR="$HOME/niobium-client" PATH="$HOME/.local/bin:$PATH"
export CMAKE_PREFIX_PATH="$NIOBIUM_CLIENT_DIR/vendor/lib/niobium-client:$NIOBIUM_CLIENT_DIR/vendor/lib/openfhe"
export NBCC_FHETCH_SIM="$NIOBIUM_CLIENT_DIR/vendor/lib/niobium-client/bin/fhetch_sim"
rc=0
bash -c "$CMD" </dev/null || rc=$?

rsync -a "${EX[@]}" --compare-dest="$STAGE/" "$APP/" "$RET/"
find "$RET" -mindepth 1 -depth -type d -empty -delete
tar -czf "$DOWN" -C "$RET" .
rm -rf "$STAGE" "$RET"
exit $rc
'@
        $script = $script.Replace('__CMD__', (ToBase64 $command))
        $script = $script.Replace('__SAFE__', $safe).Replace('__UP__', $remoteUp).Replace('__DOWN__', $remoteDown)
        Invoke-Remote $script
        $rc = $script:code

        # 3. Copy back files the command created or changed. Never deletes
        #    here, and never overwrites a file edited on this machine while
        #    the command ran.
        if ($rc -ne 97 -and $rc -ne 255) {
            Copy-FromVm $remoteDown 'down.tgz'
            if ($script:code -eq 0) {
                & $tar -xzf (Join-Path $tmp 'down.tgz') --keep-newer-files 2>$null
            } else {
                [Console]::Error.WriteLine('vm: copying results back from the VM failed')
            }
        }
    }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
exit $rc

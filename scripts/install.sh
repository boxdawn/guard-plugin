#!/bin/sh
# SessionStart on macOS and Linux: put this machine's guard build at
# ${CLAUDE_PLUGIN_DATA}/current/bdxguard.exe, the one path the PreToolUse hook
# runs on every OS (Unix ignores the extension).
#
# The build is downloaded once per version from the boxdawn/guard GitHub
# release named below, and used only if its sha256 matches the value pinned
# here. Until it is in place the hook cannot start, and onFailure "block"
# stops the command: no download, no commands.
#
# hooks.json runs this and install.ps1 from one shell-form command, which
# Claude Code hands to sh (macOS, Linux), Git Bash (Windows) or PowerShell
# (Windows without Git Bash). sh and Git Bash run its first line, which picks
# this script or install.ps1 by `uname` and execs it. PowerShell reads that
# line as `echo #` plus a block comment (`<# … #>`) and runs the last line,
# install.ps1. Two exec-form commands (`sh`, `powershell.exe`) would each be
# looked up on PATH, and the one missing on this OS would put
# "SessionStart:startup hook error" at the top of every session.
set -eu

VERSION=0.4.26
BUILD=15eb9b5fcd855e7fdb219a2d48020ee314ac28ec
SUM_MACOS_ARM64=caeba6fc65c6fd358dea47075631cfbbc0d668af8b8eb102be3501ea425fb5ff
SUM_MACOS_X64=52a6417cb2fa8e3edfec9eaa22abadee47e0a8fbf2e659b55ac8c9a6605b8080
SUM_LINUX_X64=14ece0131ec4e7919866cbd3f23d35dc8d6f99d4cc965cc18845e7252180ba0b
SUM_LINUX_ARM64=1385a3dbfed4a8ae1a8a044e5e6de27d88ce532c12dc2c1232952e19e683c5de

case "$(uname -s)" in
  Darwin) os=macos ;;
  Linux) os=linux ;;
  *) exit 0 ;;  # Windows, including Git Bash: install.ps1 does it
esac
case "$(uname -m)" in
  arm64|aarch64) arch=arm64 ;;
  x86_64|amd64) arch=x64 ;;
  *) echo "boxdawn guard: no build for $(uname -m)" >&2; exit 1 ;;
esac
case "$os-$arch" in
  macos-arm64) want=$SUM_MACOS_ARM64 ;;
  macos-x64) want=$SUM_MACOS_X64 ;;
  linux-x64) want=$SUM_LINUX_X64 ;;
  linux-arm64) want=$SUM_LINUX_ARM64 ;;
esac

dst="$CLAUDE_PLUGIN_DATA/current"
# A session opened before an update runs this script again from the older
# plugin folder. It must not put its older build over a newer one, so a build
# in place with a strictly newer VERSION is left alone.
ver_gt() {  # $1 is strictly newer than $2, both N.N.N
  case "$1$2" in *[!0-9.]*) return 1 ;; esac
  old_ifs=$IFS; IFS=.; set -- $1 $2; IFS=$old_ifs
  [ $# -eq 6 ] || return 1
  [ "$1" -gt "$4" ] || { [ "$1" -eq "$4" ] && { [ "$2" -gt "$5" ] || { [ "$2" -eq "$5" ] && [ "$3" -gt "$6" ]; }; }; }
}
keep=0
if [ -f "$dst/VERSION" ] && [ -x "$dst/bdxguard.exe" ] && ver_gt "$(cat "$dst/VERSION")" "$VERSION"; then
  keep=1
fi
if [ "$keep" -eq 0 ] && ! { [ -f "$dst/BUILD_ID" ] && [ "$(cat "$dst/BUILD_ID")" = "$BUILD" ]; }; then
  mkdir -p "$CLAUDE_PLUGIN_DATA"
  tmp=$(mktemp -d "$CLAUDE_PLUGIN_DATA/download.XXXXXX")
  trap 'rm -rf "$tmp"' EXIT
  url="https://github.com/boxdawn/guard/releases/download/v$VERSION/bdxguard-$os-$arch.tar.gz"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --proto '=https' --tlsv1.2 --retry 2 -o "$tmp/build.tar.gz" "$url"
  else
    wget -q --https-only -O "$tmp/build.tar.gz" "$url"
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    got=$(sha256sum "$tmp/build.tar.gz" | cut -d' ' -f1)
  else
    got=$(shasum -a 256 "$tmp/build.tar.gz" | cut -d' ' -f1)
  fi
  if [ "$got" != "$want" ]; then
    echo "boxdawn guard: downloaded build does not match its pinned sha256; not installed" >&2
    exit 1
  fi
  mkdir "$tmp/build"
  tar -xzf "$tmp/build.tar.gz" -C "$tmp/build"
  [ "$(cat "$tmp/build/BUILD_ID")" = "$BUILD" ] || { echo "boxdawn guard: unexpected build id" >&2; exit 1; }
  mv "$tmp/build/bdxguard" "$tmp/build/bdxguard.exe"
  chmod +x "$tmp/build/bdxguard.exe"
  rm -rf "$dst.old"
  if [ -d "$dst" ]; then mv "$dst" "$dst.old"; fi
  mv "$tmp/build" "$dst"
  rm -rf "$dst.old"
fi

# With `undo` on (unless turned off), the first snapshot of the project, also in
# the background.
case "${CLAUDE_PLUGIN_OPTION_UNDO:-}" in [Ff][Aa][Ll][Ss][Ee]|0|[Nn][Oo]) ;; *)
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ]; then
    nohup "$dst/bdxguard.exe" undo-start "$CLAUDE_PROJECT_DIR" </dev/null >/dev/null 2>&1 &
  fi ;;
esac
# Copies of projects not used for 30 days go, with undo on or off.
if [ -d "$CLAUDE_PLUGIN_DATA/undo" ]; then
  nohup "$dst/bdxguard.exe" undo-clean </dev/null >/dev/null 2>&1 &
fi

# With an API key in the plugin's settings, fetch the signed rules in the
# background (the session does not wait). Without one this opens no connection.
if [ -n "${CLAUDE_PLUGIN_OPTION_API_KEY:-}" ]; then
  nohup "$dst/bdxguard.exe" fetch-rules </dev/null >/dev/null 2>&1 &
fi

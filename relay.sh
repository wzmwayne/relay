#!/usr/bin/env bash
# relay.sh — encrypted, split-volume artifact relay over a public GitHub release.
set -euo pipefail

RELAY_REPO="${RELAY_REPO:-wzmwayne/relay}"
RELAY_KEY="${RELAY_KEY:-$HOME/.config/relay/key}"
VOL_MB="${RELAY_VOLUME_MB:-40}"
PROXY="${RELAY_PROXY:-https://cdn.gh-proxy.com/}"

die() { echo "error: $*" >&2; exit 1; }

cmd_push() {
  local tag="$1"; shift
  [ $# -gt 0 ] || die "usage: relay.sh push <tag> <path>..."
  [ -f "$RELAY_KEY" ] || die "missing key: $RELAY_KEY"
  local work; work="$(mktemp -d)"
  local name="artifact"
  echo "[1/4] packing $*"
  tar czf "$work/$name.tar.gz" "$@"
  echo "[2/4] splitting ${VOL_MB}MB"
  split -b "${VOL_MB}M" -d -a 3 "$work/$name.tar.gz" "$work/$name.enc.part"
  echo "[3/4] encrypting"
  : > "$work/MANIFEST.txt"
  echo "plaintext_sha256 $(sha256sum "$work/$name.tar.gz" | cut -d' ' -f1)" >> "$work/MANIFEST.txt"
  for f in "$work"/$name.enc.part*; do
    openssl enc -aes-256-cbc -pbkdf2 -iter 100000 -salt \
      -pass "file:$RELAY_KEY" -in "$f" -out "$f.bin"
    rm -f "$f"
    echo "$(basename "$f").bin $(stat -c%s "$f.bin") $(sha256sum "$f.bin" | cut -d' ' -f1)" >> "$work/MANIFEST.txt"
  done
  echo "[4/4] uploading to $RELAY_REPO@$tag"
  gh release view "$tag" -R "$RELAY_REPO" >/dev/null 2>&1 || \
    gh release create "$tag" -R "$RELAY_REPO" --title "$tag" --notes "relay upload $(date -u +%FT%TZ)"
  gh release upload "$tag" -R "$RELAY_REPO" --clobber "$work"/*.bin "$work/MANIFEST.txt"
  echo "done: https://github.com/$RELAY_REPO/releases/tag/$tag"
}

cmd_pull() {
  local tag="$1" dest="${2:-./relay-out}"
  mkdir -p "$dest"; local work; work="$(mktemp -d)"
  echo "[1/4] listing assets"
  gh release view "$tag" -R "$RELAY_REPO" --json assets \
    --jq '.assets[].name' > "$work/list.txt"
  grep -q 'MANIFEST.txt' "$work/list.txt" || die "no MANIFEST in $tag"
  echo "[2/4] downloading"
  while read -r name; do
    case "$name" in
      MANIFEST.txt) gh release download "$tag" -R "$RELAY_REPO" -p "$name" -D "$work" ;;
      *.bin)
        local url="https://github.com/$RELAY_REPO/releases/download/$tag/$name"
        if ! curl -fsSL --retry 3 -o "$work/$name" "${PROXY}${url}"; then
          echo "  proxy failed for $name, trying direct"; curl -fsSL --retry 3 -o "$work/$name" "$url"
        fi
        ;;
    esac
  done < "$work/list.txt"
  echo "[3/4] decrypting"
  for f in "$work"/*.bin; do
    openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 \
      -pass "file:$RELAY_KEY" -in "$f" -out "${f%.bin}"
  done
  : > "$work/all.tar.gz"
  for f in "$work"/*.enc.part*; do
    case "$f" in *.bin) continue ;; esac
    cat "$f" >> "$work/all.tar.gz"
  done
  echo "[4/4] verifying + extracting"
  local want; want="$(grep plaintext_sha256 "$work/MANIFEST.txt" | cut -d' ' -f2)"
  local got; got="$(sha256sum "$work/all.tar.gz" | cut -d' ' -f1)"
  [ "$want" = "$got" ] || die "checksum mismatch"
  tar xzf "$work/all.tar.gz" -C "$dest"
  echo "extracted to $dest"
}

case "${1:-}" in
  push) shift; cmd_push "$@" ;;
  pull) shift; cmd_pull "$@" ;;
  *) echo "usage: relay.sh {push <tag> <paths...>|pull <tag> [dest]}"; exit 1 ;;
esac

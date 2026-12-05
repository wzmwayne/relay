# relay — encrypted artifact relay

Public relay repo for moving build artifacts out of **private** GitHub Actions runs.

Private artifacts cannot be downloaded through public proxies (they need an
Authorization header), and fetching them directly is often slow. This repo
solves that: artifacts are packed, encrypted, split into volumes, uploaded to a
release here (public), and fetched through **ghproxy** at high speed.

## Layout

    releases/<tag>/
      <name>.tar.gz.enc.NNN.bin
      MANIFEST.txt        # plaintext sha256 + per-volume size/sha256

## Crypto

* AES-256-CBC, PBKDF2 (100k iterations), random salt per volume
* key file: ~/.config/relay/key (chmod 600), never committed
* each volume is independently encrypted, so a truncated download fails loudly

## Push

    export RELAY_REPO=wzmwayne/relay
    export RELAY_KEY=~/.config/relay/key
    ./relay.sh push <tag> /path/to/artifact-dir [more paths...]

## Pull

    export RELAY_REPO=wzmwayne/relay
    export RELAY_KEY=~/.config/relay/key
    ./relay.sh pull <tag> /tmp/restore

Pull uses https://cdn.gh-proxy.com/ and falls back to direct GitHub on failure.

## Notes

* volume size defaults to 40 MB (RELAY_VOLUME_MB)
* everything pushed here is **public**; only encrypted volumes are uploaded
* rotate the key if a host is compromised — old volumes become unreadable

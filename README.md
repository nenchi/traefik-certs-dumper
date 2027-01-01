# traefik-certs-dumper

[ldez/traefik-certs-dumper](https://github.com/ldez/traefik-certs-dumper), rebuilt every Sunday:

- the Go binary from upstream's release tag, built with the newest Go and the newest `golang.org/x/net`, `x/text`,
  `x/crypto`, `google.golang.org/grpc`, `grpc-gateway/v2` (the modules scanners flag in upstream's image)
- on a current Alpine with `apk upgrade`, only `ca-certificates tzdata jq` (upstream also adds `git`, unused here)

Upstream releases rarely, so its image carries months-old Go and Alpine fixes.
Image: `ghcr.io/nenchi/traefik-certs-dumper:YYYY.M.N` (+ `latest`), e.g. `2026.12.0`. Usage: as upstream.

## Tests (`tests/smoke.sh`, a failure blocks the release)

Runs the image like the NAS (traefik repo `services/traefik-certs-dumper.yml`): same entrypoint
(jq waits for certificates, then `file --version v3 --watch`), `--network none`.

- no certificates in `letsencrypt.json` yet → waits, dumps nothing
- `certs/<domain>.crt`, `private/<domain>.key`, `private/letsencrypt.key` equal the input byte for byte
- `--watch`: a renewed certificate is dumped again
- `pgrep -f traefik-certs-dumper` (the NAS healthcheck) finds the process

## Releases

`.github/workflows/build.yml` builds without cache, runs the tests, then compares a list of Alpine packages,
the Go version and the binary's Go modules with `packages.txt` of the last release:

- changed (Alpine fixes, newer Go or module, or a merged Renovate bump of Go/Alpine/upstream) → release `YYYY.M.N`
  (N counts the month's releases from 0): commit `VERSION` + `packages.txt`, tag, GitHub Release listing the changes,
  push the tested image
- first run in a new month → `YYYY.M.0` even without changes: the tag shows the month of the last rebuild
- unchanged, same month → nothing

Pull requests only build and test. A version set by hand in `VERSION` is released as is by the next run.

## License

[MIT](LICENSE) for the files in this repo. [ldez/traefik-certs-dumper](https://github.com/ldez/traefik-certs-dumper) keeps its own license (Apache 2.0).

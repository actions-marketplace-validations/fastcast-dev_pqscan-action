# Post-quantum TLS check for GitHub Actions

Fails a build when one of your sites drops below the post-quantum readiness level you choose. Runs on the free [PQC Scan](https://pqscan.fastcast.dev) service. No account or key needed.

```yaml
on:
  schedule: [{ cron: "0 6 * * 1" }]
  push: { branches: [main] }

jobs:
  post-quantum:
    runs-on: ubuntu-latest
    steps:
      - uses: fastcast-dev/pqscan-action@v1
        with:
          targets: |
            example.com
            api.example.com
          fail-under: Q2
```

| Level | Meaning |
|---|---|
| Q0 | Recorded traffic can be decrypted later |
| Q1 | Post-quantum is supported, but ordinary clients don't get it |
| Q2 | Ordinary clients get post-quantum key exchange |
| Q3 | Preferred, robust, and no old TLS versions |
| Q4 | Post-quantum certificate as well |

**Inputs:** `targets` (required), `fail-under` (default `Q2`), `server` (for a self-hosted PQC Scan).
**Output:** `results`, a JSON list of `{"target", "level", "score", "ok"}`.

The targets must be reachable from the internet. The service allows 10 new scans every 10 minutes from one address; the action waits and tries again if it's busy. Target names are sent to the PQC Scan server, and results are deleted after 30 minutes.

## Licence

[Apache-2.0](LICENSE)

# dns-check

Compare DNS answers for a domain across several resolvers and highlight
the ones that disagree. Handy when a record change is propagating, when
you suspect your ISP resolver is serving stale (or filtered) answers, or
when "it works on my machine" turns out to be DNS.

By default it asks three resolvers: your **system resolver**,
**1.1.1.1** (Cloudflare) and **8.8.8.8** (Google).

```
$ dns-check example.com
example.com A  AGREE
  RESOLVER                 STATUS     ANSWERS
  system                   OK         93.184.215.14
  1.1.1.1 (Cloudflare)     OK         93.184.215.14
  8.8.8.8 (Google)         OK         93.184.215.14
```

When one resolver is the odd one out, its row is flagged:

```
$ dns-check example.com
example.com A  DISAGREE
  RESOLVER                 STATUS     ANSWERS
  system                   OK         192.0.2.99  <- DIFF
  1.1.1.1 (Cloudflare)     OK         93.184.215.14
  8.8.8.8 (Google)         OK         93.184.215.14
```

## Install

Requires Bash and `dig` (`dnsutils` on Debian/Ubuntu, `bind-utils` on
Fedora/RHEL). No build step:

```sh
git clone https://github.com/ardi969/dns-check.git
cd dns-check
chmod +x dns-check
./dns-check example.com
# optional: put it on your PATH
sudo install -m 755 dns-check /usr/local/bin/
```

## Usage

```
dns-check [options] DOMAIN [DOMAIN...]
```

| Option | Meaning |
| --- | --- |
| `-t, --type TYPE` | Record type: `A` (default), `AAAA`, `CNAME`, `MX`, `TXT`, `NS`, `SOA`, `PTR`, `SRV`, `CAA`, ... |
| `-r, --resolver SPEC` | Resolver to query instead of the default public ones; repeatable, comma-separated allowed. `SPEC` is an IP/hostname or `label=IP` (e.g. `quad9=9.9.9.9`). |
| `--no-system` | Don't query the system resolver. |
| `--timeout SEC` | Per-query timeout, 1–60 seconds (default 5). |
| `--json` | JSON output (always an array). |
| `-q, --quiet` | Only print domains where resolvers disagree. |
| `--color` / `--no-color` | Force/disable colors (`NO_COLOR` is honored). |
| `--input FILE` | Read recorded results instead of querying (see below). |
| `-h, --help`, `--version` | Help / version. |

Examples:

```sh
dns-check example.com                     # A records, 3 resolvers
dns-check -t MX example.com gmail.com     # several domains at once
dns-check -t TXT _dmarc.example.com
dns-check -r 9.9.9.9 -r 94.140.14.14 --no-system example.com
dns-check --quiet example.com             # cron-friendly: silent if OK
dns-check --json example.com | jq '.[].agree'
```

## How comparison works

- **TTL differences are ignored.** Resolvers cache at different times, so
  TTLs almost always differ; only the answer values are compared.
- Answer order doesn't matter; sets are compared.
- The status counts too: `OK` vs `NODATA` (record type absent) vs
  `NXDOMAIN` (domain absent) are different answers. All resolvers
  returning `NXDOMAIN` is agreement.
- Rows differing from the majority answer set are flagged `<- DIFF`.
  With no majority (e.g. two resolvers disagreeing, or 1-1-1), every
  answering row is flagged.
- Failed queries (`ERROR`, `SERVFAIL`, `REFUSED`, timeouts) are **not**
  answers: they never form a majority, and any failure makes the domain
  count as not fully agreed. Note that some networks block outbound
  port 53 to public resolvers — those show up as failures, not as
  disagreement about the record itself.
- A `CNAME` chain in the answer is included as part of the answer set.

Exit codes, for scripts and cron:

| Code | Meaning |
| --- | --- |
| 0 | All resolvers agree on every domain |
| 1 | Mismatch, or some (but not all) queries failed |
| 2 | Usage error, `dig` missing, or every query failed |

## Offline mode (`--input`)

`--input FILE` compares recorded results without querying, one result
per line (`#` comments and blank lines are ignored):

```
domain|resolver|status|answer1,answer2
example.com|system|OK|192.0.2.99
example.com|1.1.1.1|OK|93.184.215.14
example.com|8.8.8.8|OK|93.184.215.14
```

Status is `OK`, `NODATA`, `NXDOMAIN`, `SERVFAIL`, `REFUSED` or `ERROR`.
Domains are taken from the file unless named on the command line. This
is mainly for testing and for comparing snapshots taken on different
machines.

## Tests

```sh
./tests/smoke.sh
```

44 offline assertions using `--input` fixtures: agreement (including
answer-order differences), majority/minority flagging, ties, NXDOMAIN
and NODATA handling, partial failures, REFUSED handling, JSON shape,
quiet mode, domain filtering, usage errors, help/version and colors.
The live `dig` path is exercised manually; it needs outbound DNS, which
not every network allows.

## License

MIT — see [LICENSE](LICENSE).

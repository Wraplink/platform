# Content protection verification

Two isolated PostgreSQL 17 runs used the real Backend, DNS Control, Edge Agent and Edge Proxy binaries. All three node roles acknowledged disabled, enabled and disabled generations. Checks covered synthetic adult suffixes, exceptions, aliases, forced destinations, active CONNECT revocation and return to unfiltered behavior. These historical results predate session-only authorization. The current lab uses loopback upstreams and acknowledged IP sessions. Agent enrollment in this lab is separate from packet forwarding tests. The isolated nftables mode test passed. No TLS interception was used.

All four Go race suites and vet passed. PostgreSQL tests covered provider rejection, rollback and migration recovery. The separate proxy lifecycle test exercised disconnect, renewal and settlement replay with 4,634,624 bytes reconciled and zero open reservations. All 28 clock and delay combinations passed. Web type checks, production build, Node tests and 43 Chromium checks passed. Hosted CI passed Chromium and WebKit. Seven local WebKit checks could not start because the browser download returned HTTP 403. Repository-wide lint reported 29 errors and 28 warnings outside the new component and spec.

## Load observations

Run LAB_LOAD=1 bash scripts/content-protection/run.sh with the sibling repositories in the integration workflow. Each pair combines TCP DNS and CONNECT. CPU is summed service ticks during the burst (100 ticks per second). RSS is summed resident pages after each burst (4096 bytes per page). Excludes PostgreSQL and fixtures. Each run tests disabled first and reuses processes. These are short samples with warm caches, retained heap and variable scheduling. They cannot establish a stable speedup or overhead percentage.

The initial enabled burst had 327 failures in 1000 pairs. After increasing the synthetic DNS receive buffer and making any failure fatal, two runs completed without errors. At 500 clients throughput fell 34% in the first corrected run and rose 73% in the second. Repeat sustained, randomized comparisons on target hardware before capacity planning.

### Corrected run 1

```text
enabled=false concurrency=1 errors=0 pairs/s=318.2 p50=3.101655ms p95=3.101655ms
services cpu_ticks=0 rss_pages=44303
enabled=false concurrency=10 errors=0 pairs/s=1704.6 p50=4.562565ms p95=5.674813ms
services cpu_ticks=1 rss_pages=44431
enabled=false concurrency=50 errors=0 pairs/s=913.3 p50=47.548738ms p95=54.098712ms
services cpu_ticks=3 rss_pages=45295
enabled=false concurrency=100 errors=0 pairs/s=1549.2 p50=54.15069ms p95=61.721888ms
services cpu_ticks=7 rss_pages=46287
enabled=false concurrency=500 errors=0 pairs/s=1893.3 p50=223.193767ms p95=253.654692ms
services cpu_ticks=34 rss_pages=51528
enabled=false concurrency=1000 errors=0 pairs/s=1797.1 p50=436.530511ms p95=540.123526ms
services cpu_ticks=70 rss_pages=60781
enabled=true concurrency=1 errors=0 pairs/s=449.0 p50=2.205619ms p95=2.205619ms
services cpu_ticks=1 rss_pages=61069
enabled=true concurrency=10 errors=0 pairs/s=1893.9 p50=4.245156ms p95=4.952523ms
services cpu_ticks=1 rss_pages=61069
enabled=true concurrency=50 errors=0 pairs/s=2634.0 p50=15.487377ms p95=18.450867ms
services cpu_ticks=2 rss_pages=61069
enabled=true concurrency=100 errors=0 pairs/s=2738.9 p50=30.290691ms p95=35.21361ms
services cpu_ticks=3 rss_pages=61197
enabled=true concurrency=500 errors=0 pairs/s=1253.1 p50=315.249574ms p95=387.347202ms
services cpu_ticks=42 rss_pages=60469
enabled=true concurrency=1000 errors=0 pairs/s=2400.8 p50=370.345777ms p95=399.646005ms
services cpu_ticks=53 rss_pages=61614
```

### Corrected run 2

```text
enabled=false concurrency=1 errors=0 pairs/s=262.6 p50=3.722217ms p95=3.722217ms
services cpu_ticks=0 rss_pages=44079
enabled=false concurrency=10 errors=0 pairs/s=1229.9 p50=5.913685ms p95=7.599781ms
services cpu_ticks=1 rss_pages=44175
enabled=false concurrency=50 errors=0 pairs/s=1018.5 p50=27.321591ms p95=45.788695ms
services cpu_ticks=5 rss_pages=44783
enabled=false concurrency=100 errors=0 pairs/s=1350.7 p50=55.7242ms p95=69.956353ms
services cpu_ticks=9 rss_pages=46191
enabled=false concurrency=500 errors=0 pairs/s=1778.6 p50=229.573059ms p95=265.135766ms
services cpu_ticks=39 rss_pages=50895
enabled=false concurrency=1000 errors=0 pairs/s=1689.0 p50=445.555207ms p95=534.457873ms
services cpu_ticks=71 rss_pages=58221
enabled=true concurrency=1 errors=0 pairs/s=752.6 p50=1.27918ms p95=1.27918ms
services cpu_ticks=0 rss_pages=58605
enabled=true concurrency=10 errors=0 pairs/s=2739.1 p50=3.11846ms p95=3.464502ms
services cpu_ticks=0 rss_pages=58605
enabled=true concurrency=50 errors=0 pairs/s=4016.9 p50=10.287437ms p95=12.214619ms
services cpu_ticks=3 rss_pages=58605
enabled=true concurrency=100 errors=0 pairs/s=4360.0 p50=18.348039ms p95=21.707452ms
services cpu_ticks=4 rss_pages=58605
enabled=true concurrency=500 errors=0 pairs/s=3083.1 p50=137.15782ms p95=156.269915ms
services cpu_ticks=24 rss_pages=55713
enabled=true concurrency=1000 errors=0 pairs/s=2569.7 p50=298.930486ms p95=348.08891ms
services cpu_ticks=51 rss_pages=58063
```

The two measured runs preceded the final aggregate timing counters and two-slot cache. A subsequent functional service run passed all three generations. During a race rerun the DNS reporter regression test canceled a request before the client processed the response. Waiting for the delivery counter fixed the test without changing production reporting. Five consecutive race repetitions passed.

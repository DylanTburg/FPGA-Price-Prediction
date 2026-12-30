# From public quotes to a frozen model

## Data selection

The source is Binance USD-M futures LTCUSDT daily bookTicker archives from 1–10 January 2024 UTC. The experiment needs ordered best-bid and best-ask changes. This feed supplies both sides, sizes, update IDs and exchange timestamps. It does not identify individual orders, trades or queue priority. Prices and sizes use integer units of 0.01 and 0.001 respectively. The exact archives were checked against the exchange SHA-256 checksums. tools/sources.sha256 pins the bytes for repeat runs.

The ten ZIPs total about 273 MiB. They stay under data and are read directly by pandas. Budget several GB of free RAM and disk for the Python environment and processing. The downloader uses public HTTPS only, needs no API key and stops on digest differences. If access is unavailable the shipped checkpoint, fixtures, board test and CPU benchmark work offline after prerequisites. See the [source archive](https://data.binance.vision/?prefix=data/futures/um/daily/bookTicker/LTCUSDT/) and [publisher documentation](https://github.com/binance/binance-public-data). Check data terms before public redistribution.

The instrument and dates were chosen for manageable, reproducible multi-day coverage before fitting. This is a historical pilot on one market. Ten days cannot establish stability across instruments, market regimes or years.

## Causal examples

At input row t the target is sign((bid + ask)[t+10] − (bid + ask)[t]). Summing the two sides preserves a half tick without floating point. Classes 0, 1 and 2 mean down, unchanged and up. The horizon counts quote updates, not trades or milliseconds. The last ten origins and the first 32 rows of each file are excluded. No features or targets cross a file boundary. Update IDs must increase, transaction times must be nondecreasing, prices positive and the book uncrossed. Gaps in the sequence of exchange IDs are permitted. These checks do not guarantee feed completeness.

Define B and A as prices in cents, U and V as displayed bid and ask sizes in thousandths, M = B + A, T as transaction time in milliseconds and I = floor(4096(U−V)/(U+V)). Each feature is saturated to signed int16. Floor division rounds toward negative infinity. This matters when reproducing negative values in another language.

| Word | Feature |
|---|---|
| 0 | A − B |
| 1, 2 | floor(U/100), floor(V/100) |
| 3 | I |
| 4, 5 | One-event change in U, V respectively, each floor-divided by 100 |
| 6 | T[t] − T[t−1] |
| 7–10 | Change in M over 1, 4, 16, 32 updates |
| 11, 12 | I four and sixteen updates ago |
| 13, 14 | Sum of best-quote order flow increments over 4 and 16 updates, floor-divided by 100 |
| 15 | T[t] − T[t−32] |

For the bid-side increment add the current size if B did not fall and subtract the previous size if B did not rise. Apply the same formula to −A and V, then subtract the ask-side result from the bid-side result. This quantity includes changes to displayed liquidity. It does not identify the cause of a change.

## Training and compilation

[Training](../tools/train.py) uses CatBoost 1.2.10, 64 symmetric depth-six trees, MultiClass loss, learning rate 0.12, 48 candidate borders per numerical feature at most and seed 1701. The 1,066,047 training rows split into 105,042 down, 855,629 flat and 105,376 up. Class weights are N / (3 × class count). Every tenth eligible training origin was retained. January 7–8 supplied 4,131,511 validation rows and January 9–10 supplied 4,874,873 test rows.

A strict integer comparison against a real-valued threshold is identical to comparing against its floor. [Conversion](../tools/generate.py) scales leaf scores by 4,096 and rounds them. On the test set, 1,172 decisions changed versus floating point. Balanced accuracy changed from 58.5354% to 58.5348%. [Daily confusion matrices](../generated/quality.json) include adjacent predictions whose target intervals overlap.

For leaf scores d, f and u, store d, f and r = d + f + u. Among 4,096 leaves, 419 residuals are −1, 3,226 are zero and 451 are +1. The two-bit signed field preserves them. Over all trees, let D, F and R denote the sums. The up score is R − D − F. The hardware also evaluates D − U = 2D + F − R and F − U = 2F + D − R directly so the class logic can run in parallel with reconstruction. Ties favor down, then flat, then up. The residual transformation preserves the integer predictor exactly.

Widths alone save 367 of 2,304 leaf tables. Replacing 651 up bits with 128 residual bits saves another 523, for 1,414 generated tables. [The generator](../tools/compact.py) checks score bounds before emitting the LUTs. [The quote specialization](../path/specialize.py) maps 223 distinct tests into 384 tree input positions. A changed model requires regenerated logic and a new bitstream.

![Stages from accepting a quote to registering a response](figures/quote.png)

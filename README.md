# Uniswap v3 EOD reserves and prices (Ethereum) - ClickHouse solution

Solution to the Senior Blockchain Data Analyst SQL assignment: compute end-of-day
token reserves and token0-in-token1 prices for every Uniswap v3 pool on Ethereum,
from the raw event tables (`Factory_PoolCreated`, `Pool_Mint`, `Pool_Burn`,
`Pool_Swap`, `tokens`).

## Run

```bash
# with the assignment's ClickHouse instance loaded (setup.sql)
clickhouse client --queries-file reserves.sql
clickhouse client --queries-file prices.sql
clickhouse client --queries-file reconciliation.sql   # the extension, below
```

Both scripts create views (`reserves`, `reserves_gap_filled`, `prices`) so they slot
into a dbt/incremental layer without materialising twice.

## Verify

Synthetic fixtures reproduce the full logic without the production dataset:

```bash
cat test/setup_synthetic.sql reserves.sql prices.sql test/checks.sql | clickhouse local --multiquery
```

Prints `PASS` six times. Coverage: base reserves and EOD prices, forward-fill across an
inactive day, duplicate-token dedup, checksummed-vs-lowercase address joins, and the
reconciliation flag resolving to the exact EOD transaction (`0xs2b`).

## Approach

### Reserves (`reserves.sql`)
A v3 pool's token balance moves on three events, so reserves are the cumulative net
flow:

| Event | delta token0 | delta token1 |
|---|---|---|
| Mint | `+in_amount0` | `+in_amount1` |
| Swap | `+in_amount0` | `+in_amount1` (already signed from the pool's POV) |
| Burn | `-in_amount0` | `-in_amount1` |

Events are unioned into a single flow stream, collapsed to one net flow per pool per
day, then a cumulative window sum gives the EOD balance. Collapsing to daily net
flows *before* the window keeps the running sum over days (hundreds) rather than raw
events (millions).

**Modelling note (stated on purpose):** in v3, `Burn` credits tokens to the
position's *tokens-owed* accumulator; the tokens leave the pool on `Collect`, which
is not in this dataset. Using `Burn` as the balance-decrease proxy is the standard
net-flow reconstruction and is what analytics platforms use; it can differ from the
true ERC20 balance by burned-but-uncollected liquidity plus collected fees. `Swap`
needs no proxy because the event delta is exact and signed.

### Prices (`prices.sql`)
v3 price comes from `sqrtPriceX96`, not the reserve ratio (concentrated liquidity
means reserves are not the marginal price). For the last swap of each day
(`argMax(in_sqrtPriceX96, (block_number, log_index))`):

```
price(token0 in token1) = (sqrtPriceX96 / 2^96)^2 * 10^(decimals0 - decimals1)
```

The formula is round-trip verified (0.0000% error) against a known USDC/WETH price in
both token orderings. `sqrtPriceX96` is cast to Float64 and divided before squaring to
stay in range; for bit-exact output, square in Int256 and scale with `Decimal(76,38)`.

## The technical considerations, answered

- **Incremental updates.** Views are append-friendly: the daily-net CTE is a pure
  aggregate over new blocks, and the cumulative sum only needs the prior EOD balance
  per pool. In dbt, materialise `daily_net` incrementally keyed on `(pool, day)` and
  keep the window sum in a downstream model seeded by the last snapshot.
- **Optimisation.** Pre-aggregating to daily net flow shrinks the windowed set by
  ~4-5 orders of magnitude; `argMax` for EOD price is a single pass; the joins to
  `pool_tokens`/`tokens` are small dimension joins.
- **Indexing / partitioning.** Source tables are `MergeTree` ordered by block; add
  `PARTITION BY toYYYYMM(block_timestamp)` so daily aggregates prune by month, and
  `ORDER BY (address, block_timestamp)` on the event tables so per-pool scans are
  contiguous.
- **Inactive pairs.** A pool with no events on a day yields no base row. The
  `reserves_gap_filled` view densifies each pool's calendar from first activity to the
  reporting date and forward-fills via an `ASOF LEFT JOIN` to the most recent prior EOD
  row (matches the greatest `reserves.timestamp <= calendar_day`). A plain window /
  `anyLast` leaves NULLs on gap days, so ASOF is the correct primitive here.
- **Gap filling.** Forward-fill is the right default for a stock quantity (reserves)
  and a last-trade price; a pool that stops trading holds its last reserve/price until
  the next event.
- **Address hygiene + duplicate dimensions.** Every join key is `lower()`-normalised so
  a checksummed-vs-lowercase difference between event `address` and Factory `in_pool`
  cannot silently drop pools; `tokens` is de-duplicated to one row per address so a
  repeated token row cannot fan out the price rows.

## Extension: reconcile vs Token Terminal live prices, trace drift to the block
`reconciliation.sql` sketches the differentiator: join the computed EOD `prices`
against Token Terminal's published EOD price for the same pool/day, flag rows whose
relative error exceeds a tolerance, and for each flagged day surface the specific
last-swap `transaction_hash` + `block_number` that set the EOD `sqrtPriceX96`. That
turns a price discrepancy into a single on-chain transaction to inspect - which is
exactly the "trace every metric back to the transaction" workflow the Onchain
Analytics Engineer role asks for. (Requires the Token Terminal reference series;
wire it in as an external table or API pull.)

## Assumptions and limits
- Ethereum mainnet, v3 canonical factory; `chain` hard-coded `'ethereum'` to match the
  requested output schema.
- Reserves in raw token units (divide by `10^decimals` for human units).
- `Collect` absent (see the reserves note); prices are last-trade, not TWAP.

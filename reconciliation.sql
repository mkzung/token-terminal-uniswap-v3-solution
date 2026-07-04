-- reconciliation.sql  (extension)
-- Reconcile the computed EOD prices against Token Terminal's published EOD price for
-- the same pool/day, and for every material discrepancy surface the exact last-swap
-- transaction that set the EOD sqrtPriceX96 - so a drift becomes one on-chain
-- transaction to inspect, not a mystery.
--
-- Requires a reference series loaded from Token Terminal, e.g.
--   CREATE TABLE tt_reference_prices (timestamp Date, pool_address String, price Float64)
-- populated via an external table / API pull.

WITH eod_last_swap AS (        -- the transaction that set each pool's EOD price
    SELECT
        lower(address) AS pool_address,   -- lower-cased to match the `prices` view
        toDate(block_timestamp) AS d,
        argMax(transaction_hash, (block_number, log_index)) AS eod_tx,
        argMax(block_number,     (block_number, log_index)) AS eod_block
    FROM uni_v3_Pool_Swap_event
    GROUP BY pool_address, d
)
SELECT
    p.timestamp,
    p.pool_address,
    p.price                                          AS computed_price,
    r.price                                          AS tt_price,
    abs(p.price - r.price) / nullIf(r.price, 0)      AS rel_error,
    s.eod_tx                                         AS eod_transaction_hash,
    s.eod_block                                      AS eod_block_number
FROM prices p
INNER JOIN tt_reference_prices r
        ON r.pool_address = p.pool_address AND r.timestamp = p.timestamp
LEFT JOIN eod_last_swap s
        ON s.pool_address = p.pool_address AND s.d = p.timestamp
WHERE abs(p.price - r.price) / nullIf(r.price, 0) > 0.01    -- 1% tolerance
ORDER BY rel_error DESC;

-- Common, explainable drift sources this surfaces:
--  - timezone / EOD cutoff mismatch (UTC midnight vs venue close) -> the eod_tx will
--    sit right at the boundary;
--  - a thin pool whose last trade is stale vs a TWAP/aggregated reference;
--  - token-decimal or token0/token1 ordering mistakes -> constant multiplicative offset.

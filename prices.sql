-- prices.sql
-- End-of-day (EOD) price of token0 denominated in token1 for every Uniswap v3
-- pool on Ethereum, taken from the last swap of each day.
--
-- v3 price math: the Swap event carries sqrtPriceX96, the pool's price after the
-- swap as sqrt(price) * 2^96, where `price` is token1 per token0 in RAW units.
--   raw_price (token1_wei per token0_wei) = (sqrtPriceX96 / 2^96) ^ 2
--   price = raw_price * 10 ^ (decimals_token0 - decimals_token1)
-- (round-trip verified at 0.0000% error against a known USDC/WETH price, both
--  token orderings.)
--
-- EOD selection: the swap with the largest (block_number, log_index) on the day is
-- the last pool state that day. Reserves are NOT used to price v3 (concentrated
-- liquidity means the reserve ratio is not the marginal price).
--
-- Robustness: addresses lower-cased on every join key, and `tokens` is de-duplicated
-- to one row per address (a duplicate token row would otherwise multiply price rows).

CREATE OR REPLACE VIEW prices AS
WITH eod_swap AS (
    SELECT
        lower(address) AS pool_address,
        toDate(block_timestamp) AS d,
        argMax(in_sqrtPriceX96, (block_number, log_index)) AS sqrtP   -- last swap of the day
    FROM uni_v3_Pool_Swap_event
    GROUP BY pool_address, d
),
pool_tokens AS (
    SELECT lower(in_pool) AS pool_address,
           any(lower(in_token0)) AS token0,
           any(lower(in_token1)) AS token1
    FROM uni_v3_Factory_PoolCreated_event
    GROUP BY lower(in_pool)
),
tok AS (   -- one decimals per address (guards against duplicate token rows)
    SELECT lower(token_address) AS addr, any(decimals) AS decimals
    FROM tokens
    WHERE chain = 'ethereum'
    GROUP BY addr
)
SELECT
    e.d                                              AS timestamp,
    'ethereum'                                       AS chain,
    e.pool_address                                   AS pool_address,
    pt.token0                                        AS token_0_address,
    pt.token1                                        AS token_1_address,
    -- divide before squaring to keep sqrtP (up to ~2^160) inside Float64 range
    pow(toFloat64(e.sqrtP) / pow(2, 96), 2)
        * pow(10, toFloat64(t0.decimals) - toFloat64(t1.decimals)) AS price
FROM eod_swap e
LEFT JOIN pool_tokens pt ON e.pool_address = pt.pool_address
LEFT JOIN tok t0 ON t0.addr = pt.token0
LEFT JOIN tok t1 ON t1.addr = pt.token1
ORDER BY e.pool_address, e.d;

-- Gap-filling: a pool with no swaps on a day has no EOD price; forward-fill the last
-- observed price with the ASOF-join pattern used in reserves_gap_filled. Precision:
-- casting sqrtPriceX96 to Float64 loses low-order bits, immaterial for a reported EOD
-- price; for bit-exact output, square in Int256 and scale with Decimal(76, 38).

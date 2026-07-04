-- reserves.sql
-- End-of-day (EOD) token reserves for every Uniswap v3 pool on Ethereum,
-- reconstructed from the three pool-balance-changing event streams.
--
-- Reserve model (pool token balance deltas):
--   Mint : +in_amount0, +in_amount1   LP deposits tokens into the pool
--   Swap : +in_amount0, +in_amount1   event amounts are SIGNED from the pool's
--                                      point of view (>0 = token came into the pool)
--   Burn : -in_amount0, -in_amount1   LP removes liquidity
--
-- Known approximation, stated explicitly: in Uniswap v3, Burn credits the tokens to
-- the position's "tokens owed" and the actual transfer out of the pool happens on
-- Collect. Collect is not in this dataset, so Burn is used as the proxy for the
-- balance decrease. This is the standard net-flow reconstruction; it can differ from
-- the on-chain ERC20 balance by burned-but-uncollected liquidity plus collected fees.
--
-- Addresses are lower-cased on every join key so a case difference between event
-- `address` and Factory `in_pool` (checksummed vs lower-cased sources) cannot silently
-- drop pools.

-- ---------------------------------------------------------------------------
-- Base incremental model: EOD reserves on active days only
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW reserves AS
WITH flows AS (
    SELECT lower(address) AS pool_address, block_timestamp, in_amount0 AS d0, in_amount1 AS d1
    FROM uni_v3_Pool_Mint_event
    UNION ALL
    SELECT lower(address), block_timestamp, -in_amount0, -in_amount1
    FROM uni_v3_Pool_Burn_event
    UNION ALL
    SELECT lower(address), block_timestamp, in_amount0, in_amount1
    FROM uni_v3_Pool_Swap_event
),
daily_net AS (   -- collapse to one net flow per pool per day BEFORE the window sum
    SELECT pool_address, toDate(block_timestamp) AS d, sum(d0) AS net0, sum(d1) AS net1
    FROM flows
    GROUP BY pool_address, d
),
pool_tokens AS (   -- pool -> token0/token1 (a pool is created once), lower-cased
    SELECT lower(in_pool) AS pool_address,
           any(lower(in_token0)) AS token0,
           any(lower(in_token1)) AS token1
    FROM uni_v3_Factory_PoolCreated_event
    GROUP BY lower(in_pool)
)
SELECT
    dn.d                                    AS timestamp,
    'ethereum'                              AS chain,
    dn.pool_address                         AS pool_address,
    pt.token0                               AS token_0_address,
    pt.token1                               AS token_1_address,
    sum(dn.net0) OVER w                     AS reserve_0,
    sum(dn.net1) OVER w                     AS reserve_1
FROM daily_net dn
LEFT JOIN pool_tokens pt ON dn.pool_address = pt.pool_address
WINDOW w AS (PARTITION BY dn.pool_address ORDER BY dn.d
             ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
ORDER BY dn.pool_address, dn.d;

-- Reserves are RAW token units (wei). Human units = reserve_x / 10^decimals
-- (join `tokens` on token_x_address); kept raw so no precision is lost upstream.


-- ---------------------------------------------------------------------------
-- Gap-filled variant: dense daily series, last reserve carried across idle days
-- ---------------------------------------------------------------------------
-- Inactive pools emit no events, so the base model has date gaps. Build a per-pool
-- calendar from first activity to the last global day and ASOF-join the most recent
-- prior EOD row. ASOF LEFT JOIN matches the greatest reserves.timestamp <= calendar
-- day, i.e. a correct forward-fill (a plain window/anyLast leaves NULLs on gap days).
CREATE OR REPLACE VIEW reserves_gap_filled AS
WITH bounds AS (
    SELECT pool_address, min(timestamp) AS first_day,
           (SELECT max(timestamp) FROM reserves) AS last_day
    FROM reserves GROUP BY pool_address
),
calendar AS (
    SELECT b.pool_address,
           b.first_day + toIntervalDay(arrayJoin(
               range(0, toUInt32(dateDiff('day', b.first_day, b.last_day)) + 1))) AS d
    FROM bounds b
)
SELECT
    c.d               AS timestamp,
    'ethereum'        AS chain,
    c.pool_address    AS pool_address,
    r.token_0_address AS token_0_address,
    r.token_1_address AS token_1_address,
    r.reserve_0       AS reserve_0,
    r.reserve_1       AS reserve_1
FROM calendar c
ASOF LEFT JOIN reserves r
    ON c.pool_address = r.pool_address AND c.d >= r.timestamp
ORDER BY c.pool_address, c.d;

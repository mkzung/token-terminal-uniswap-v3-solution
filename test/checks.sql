-- Assertions over the synthetic fixtures. Each SELECT prints "PASS" / "FAIL".
-- Expected reserves poolA: d1 1100000000 / 970000000000000000 ; d2 940000000 / 888000000000000000
-- Expected prices  poolA: d1 0.0003 ; d2 0.00031

SELECT if(groupArray((toString(reserve_0), toString(reserve_1))) =
          [('1100000000','970000000000000000'), ('940000000','888000000000000000')],
          'PASS', 'FAIL') AS check_reserves_poolA
FROM (SELECT reserve_0, reserve_1 FROM reserves WHERE pool_address='0xpoola' ORDER BY timestamp);

SELECT if(groupArray(round(price,6)) = [0.0003, 0.00031], 'PASS', 'FAIL') AS check_prices_poolA
FROM (SELECT price FROM prices WHERE pool_address='0xpoola' ORDER BY timestamp);

SELECT if(max(c) = 1, 'PASS', 'FAIL') AS check_dedup_no_fanout
FROM (SELECT count() c FROM prices WHERE pool_address='0xpoolb' GROUP BY timestamp);

SELECT if(any(token_0_address) = '0xusdc', 'PASS', 'FAIL') AS check_case_insensitive_join
FROM prices WHERE pool_address='0xpoolc';

SELECT if(any(reserve_0) = 2010000000, 'PASS', 'FAIL') AS check_gapfill_forward_fill
FROM reserves_gap_filled WHERE pool_address='0xpoolb' AND timestamp='2025-01-02';

-- reconciliation: requires reconciliation.sql to have run just before this file
SELECT if(count() = 1 AND any(eod_transaction_hash) = '0xs2b', 'PASS', 'FAIL') AS check_reconciliation_flag
FROM (
    WITH eod_last_swap AS (
        SELECT lower(address) AS pool_address, toDate(block_timestamp) AS d,
               argMax(transaction_hash, (block_number, log_index)) AS eod_tx
        FROM uni_v3_Pool_Swap_event GROUP BY pool_address, d)
    SELECT p.timestamp, s.eod_tx AS eod_transaction_hash
    FROM prices p
    INNER JOIN tt_reference_prices r ON r.pool_address = p.pool_address AND r.timestamp = p.timestamp
    LEFT JOIN eod_last_swap s ON s.pool_address = p.pool_address AND s.d = p.timestamp
    WHERE abs(p.price - r.price) / nullIf(r.price, 0) > 0.01);

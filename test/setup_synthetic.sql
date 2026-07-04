-- Synthetic fixtures to verify reserves.sql / prices.sql end-to-end without the production dataset.
-- Run: cat test/setup_synthetic.sql reserves.sql prices.sql test/checks.sql | clickhouse local --multiquery
-- Each assertion in test/checks.sql prints PASS or FAIL.

CREATE TABLE tokens (chain String, name String, symbol String, token_address String, decimals Int32, launch_timestamp DateTime) ENGINE=Memory;
INSERT INTO tokens VALUES
 ('ethereum','USD Coin','USDC','0xusdc',6,'2024-01-01 00:00:00'),
 ('ethereum','Wrapped Ether','WETH','0xweth',18,'2024-01-01 00:00:00'),
 ('ethereum','dup row','USDC','0xusdc',6,'2024-06-01 00:00:00');   -- duplicate address on purpose

CREATE TABLE uni_v3_Factory_PoolCreated_event (block_timestamp DateTime, block_number UInt64, transaction_hash String, log_index UInt64, address String, removed Boolean, in_token0 String, in_token1 String, in_fee Int256, in_tickSpacing Int256, in_pool String) ENGINE=Memory;
INSERT INTO uni_v3_Factory_PoolCreated_event VALUES
 ('2024-12-31 00:00:00',1,'0xc',0,'0xfactory',0,'0xusdc','0xweth',3000,60,'0xpoolA'),
 ('2024-12-31 00:00:00',2,'0xc',0,'0xfactory',0,'0xusdc','0xweth',3000,60,'0xpoolB'),
 ('2024-12-31 00:00:00',3,'0xc',0,'0xfactory',0,'0xusdc','0xweth',3000,60,'0xPOOLc');  -- checksummed vs lower

CREATE TABLE uni_v3_Pool_Mint_event (block_timestamp DateTime, block_number UInt64, transaction_hash String, log_index UInt64, address String, removed Boolean, in_sender String, in_owner String, in_tickLower Int256, in_tickUpper Int256, in_amount Int256, in_amount0 Int256, in_amount1 Int256) ENGINE=Memory;
INSERT INTO uni_v3_Pool_Mint_event VALUES
 ('2025-01-01 10:00:00',10,'0xm1',0,'0xpoolA',0,'0xs','0xo',-100,100,1,1000000000,1000000000000000000),
 ('2025-01-01 10:00:00',10,'0xm2',0,'0xpoolB',0,'0xs','0xo',-1,1,1,2000000000,2000000000000000000);

CREATE TABLE uni_v3_Pool_Burn_event (block_timestamp DateTime, block_number UInt64, transaction_hash String, log_index UInt64, address String, removed Boolean, in_tickLower Int256, in_tickUpper Int256, in_amount Int256, in_amount0 Int256, in_amount1 Int256) ENGINE=Memory;
INSERT INTO uni_v3_Pool_Burn_event VALUES
 ('2025-01-02 09:00:00',20,'0xb1',0,'0xpoolA',0,-100,100,1,100000000,100000000000000000);

CREATE TABLE uni_v3_Pool_Swap_event (block_timestamp DateTime, block_number Int64, transaction_hash String, log_index Int64, address String, removed Boolean, in_sender String, in_recipient String, in_amount0 Int256, in_amount1 Int256, in_sqrtPriceX96 Int256, in_liquidity Int256, in_tick Int256) ENGINE=Memory;
INSERT INTO uni_v3_Pool_Swap_event VALUES
 ('2025-01-01 12:00:00',11,'0xs1',0,'0xpoolA',0,'0xa','0xb',100000000,-30000000000000000,1372272028650297976024856118884715,1,0),
 ('2025-01-02 08:00:00',19,'0xs2a',0,'0xpoolA',0,'0xa','0xb',-10000000,3000000000000000,1349206990517814290765069076987842,1,0),
 ('2025-01-02 15:00:00',21,'0xs2b',0,'0xpoolA',0,'0xa','0xb',-50000000,15000000000000000,1394955747674409575852396715919966,1,0),
 ('2025-01-01 12:00:00',12,'0xsb1',0,'0xpoolB',0,'0xa','0xb',10000000,-5000000000000000,1771595571142957102961017161607260,1,0),
 ('2025-01-03 12:00:00',30,'0xsb3',0,'0xpoolB',0,'0xa','0xb',10000000,-6000000000000000,1940685714182491852533977682922057,1,0),
 ('2025-01-01 12:00:00',13,'0xsc1',0,'0xpoolc',0,'0xa','0xb',10000000,-3000000000000000,1372272028650297976024856118884715,1,0);

CREATE TABLE tt_reference_prices (timestamp Date, pool_address String, price Float64) ENGINE=Memory;
INSERT INTO tt_reference_prices VALUES ('2025-01-02','0xpoola',0.0004);  -- vs computed 0.00031 => flags

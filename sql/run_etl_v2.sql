-- ==================================================================================
-- Insight Architects · Run ETL V2.0
-- Run this after both V2.0 scripts have been executed once.
-- ==================================================================================
USE db_demand_supply;
TRUNCATE TABLE psa_demand_supply_raw;
LOAD DATA INFILE 'C:/ProgramData/MySQL/MySQL/MySQL Server 8.0/Uploads/demand_supply_planning.csv'
INTO TABLE psa_demand_supply_raw FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\r\n' IGNORE 1 LINES;
CALL sp_run_etl('demand_supply_planning.csv');

-- Verify
SELECT COUNT(*) AS product_rows FROM dim_product;
SELECT COUNT(*) AS demand_fact_rows FROM fact_demand_fulfillment;
SELECT COUNT(*) AS inventory_fact_rows FROM fact_inventory_snapshot;
SHOW TABLES;

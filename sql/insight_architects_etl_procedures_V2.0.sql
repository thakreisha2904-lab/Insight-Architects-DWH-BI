-- ==================================================================================
-- Insight Architects · Group 2 · Data Warehousing & BI (HFU, WS 2026/27)
-- File: insight_architects_etl_procedures_V2.0.sql      Target: MySQL 8.4 / Workbench
-- ----------------------------------------------------------------------------------
-- PREREQUISITE: insight_architects_load_dataset_V2.0.sql has run once.
--
-- What this script adds:
--   Part A  control tables  ctl_etl_run · ctl_etl_step_log · ctl_dq_check_result
--   Part B  stored procedures – a repeatable monthly ETL run:
--             sp_run_etl  ->  sp_dq_checks -> sp_load_dwh -> sp_load_dimensions
--                         ->  sp_load_facts -> sp_reconcile
--   Part C  analytics views (ABC, reorder point, safety stock scenarios, KPI status)
--   Part D  how to run, re-run and test it
--
-- Naming convention: dim_, fact_, analysis_, ctl_, psa_, dwh_, kpi_
-- ==================================================================================

USE db_demand_supply;
SET SQL_SAFE_UPDATES = 0;


-- **********************************************************************************
-- A. Control tables (run log, step log, data quality results)
-- ----------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ctl_etl_run (
  run_id            INT          NOT NULL AUTO_INCREMENT,
  source_file_name  VARCHAR(200),
  start_ts          DATETIME     NOT NULL,
  end_ts            DATETIME,
  status_code       VARCHAR(10)  NOT NULL,          -- RUNNING / SUCCESS / FAILED
  month_count       INT,
  message_text      VARCHAR(500),
  CONSTRAINT ctl_etl_run_pk PRIMARY KEY (run_id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS ctl_etl_step_log (
  run_id        INT          NOT NULL,
  step_nbr      TINYINT      NOT NULL,
  step_name     VARCHAR(60)  NOT NULL,
  start_ts      DATETIME     NOT NULL,
  end_ts        DATETIME     NOT NULL,
  row_count     INT,
  status_code   VARCHAR(10)  NOT NULL,
  CONSTRAINT ctl_etl_step_log_pk PRIMARY KEY (run_id, step_nbr),
  CONSTRAINT ctl_etl_step_log_fk1 FOREIGN KEY (run_id) REFERENCES ctl_etl_run (run_id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS ctl_dq_check_result (
  run_id         INT           NOT NULL,
  check_nbr      TINYINT       NOT NULL,
  check_name     VARCHAR(80)   NOT NULL,
  expected_text  VARCHAR(80),
  actual_value   DECIMAL(18,2),
  status_code    VARCHAR(10)   NOT NULL,           -- PASS / WARN / FAIL
  CONSTRAINT ctl_dq_check_result_pk PRIMARY KEY (run_id, check_nbr),
  CONSTRAINT ctl_dq_check_result_fk1 FOREIGN KEY (run_id) REFERENCES ctl_etl_run (run_id)
) ENGINE=InnoDB;


-- **********************************************************************************
-- B. Stored procedures
-- ----------------------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_log_step;
DROP PROCEDURE IF EXISTS sp_dq_checks;
DROP PROCEDURE IF EXISTS sp_load_dwh;
DROP PROCEDURE IF EXISTS sp_load_dimensions;
DROP PROCEDURE IF EXISTS sp_load_facts;
DROP PROCEDURE IF EXISTS sp_reconcile;
DROP PROCEDURE IF EXISTS sp_run_etl;

DELIMITER $$

-- B.1 Write one line into the step log -------------------------------------------
CREATE PROCEDURE sp_log_step(IN p_run_id INT, IN p_step_nbr TINYINT, IN p_step_name VARCHAR(60),
                             IN p_start_ts DATETIME, IN p_row_count INT)
BEGIN
  INSERT INTO ctl_etl_step_log (run_id, step_nbr, step_name, start_ts, end_ts, row_count, status_code)
  VALUES (p_run_id, p_step_nbr, p_step_name, p_start_ts, NOW(), p_row_count, 'OK');
END$$

-- B.2 Data quality checks on the PSA – stops the run on FAIL ---------------------
CREATE PROCEDURE sp_dq_checks(IN p_run_id INT)
BEGIN
  DECLARE v_rows, v_dup, v_missing, v_negative, v_stockout_rule, v_bad_month INT;
  DECLARE v_fail INT DEFAULT 0;

  SELECT COUNT(*) INTO v_rows FROM psa_demand_supply_raw;
  SELECT COUNT(*) INTO v_dup FROM (SELECT sku_id, month FROM psa_demand_supply_raw
                                   GROUP BY sku_id, month HAVING COUNT(*) > 1) x;
  SELECT COUNT(*) INTO v_missing FROM psa_demand_supply_raw
   WHERE COALESCE(TRIM(sku_id), '') = '' OR COALESCE(TRIM(month), '') = ''
      OR COALESCE(TRIM(actual_demand_units), '') = '' OR COALESCE(TRIM(forecast_units), '') = '';
  SELECT COUNT(*) INTO v_bad_month FROM psa_demand_supply_raw
   WHERE STR_TO_DATE(LEFT(TRIM(month), 10), '%Y-%m-%d') IS NULL;
  SELECT COUNT(*) INTO v_negative FROM psa_demand_supply_raw
   WHERE CAST(actual_demand_units AS SIGNED) < 0 OR CAST(onhand_inventory_units AS SIGNED) < 0;
  SELECT COUNT(*) INTO v_stockout_rule FROM psa_demand_supply_raw
   WHERE IF(LEAST(CAST(actual_demand_units AS SIGNED),
                  CAST(onhand_inventory_units AS SIGNED) + CAST(planned_receipts_units AS SIGNED))
            < CAST(actual_demand_units AS SIGNED), 1, 0) <> CAST(stockout_flag AS SIGNED);

  INSERT INTO ctl_dq_check_result (run_id, check_nbr, check_name, expected_text, actual_value, status_code) VALUES
  (p_run_id, 1, 'PSA rows loaded',                 '> 0',  v_rows,          IF(v_rows > 0, 'PASS', 'FAIL')),
  (p_run_id, 2, 'Duplicate SKU-months',            '= 0',  v_dup,           IF(v_dup = 0, 'PASS', 'FAIL')),
  (p_run_id, 3, 'Missing keys or demand/forecast', '= 0',  v_missing,       IF(v_missing = 0, 'PASS', 'FAIL')),
  (p_run_id, 4, 'Month not a valid date',          '= 0',  v_bad_month,     IF(v_bad_month = 0, 'PASS', 'FAIL')),
  (p_run_id, 5, 'Negative demand or stock',        '= 0',  v_negative,      IF(v_negative = 0, 'PASS', 'WARN')),
  (p_run_id, 6, 'Stockout flag vs. derived rule',  '= 0',  v_stockout_rule, IF(v_stockout_rule = 0, 'PASS', 'WARN'));

  SELECT COUNT(*) INTO v_fail FROM ctl_dq_check_result WHERE run_id = p_run_id AND status_code = 'FAIL';
  IF v_fail > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Data quality check failed - see ctl_dq_check_result';
  END IF;
END$$

-- B.3 PSA -> DWH: replace only the months contained in the new file --------------
CREATE PROCEDURE sp_load_dwh(IN p_run_id INT)
BEGIN
  DECLARE v_start DATETIME DEFAULT NOW();
  DECLARE v_rows INT;
  DELETE d FROM dwh_demand_supply d JOIN tmp_batch_month b ON b.month_start_date = d.month_start_date;
  INSERT INTO dwh_demand_supply (
    record_nbr, sku_nbr, month_start_date, sku_description, product_group_name, uom_code,
    produced_inhouse_flag, line_code, priority_level_code, forecast_method_name,
    base_monthly_demand_qty, avg_monthly_demand_est_qty, forecast_qty, actual_demand_qty,
    forecast_error_qty, absolute_error_qty, ape_ratio, fulfilled_qty, unfulfilled_qty,
    supplier_lead_time_days, transit_days, total_lead_time_days,
    safety_stock_qty, safety_stock_z90_qty, safety_stock_z95_qty, safety_stock_z98_qty,
    reorder_point_qty, on_hand_qty, planned_receipt_qty, replenishment_order_qty,
    production_plan_qty, moq_qty, unit_cost_amount, selling_price_amount,
    inventory_value_amount, holding_cost_annual_ratio, holding_cost_amount, revenue_amount,
    expiry_value_amount, days_of_inventory_days, fill_rate_ratio, stockout_flag, slob_flag,
    po_on_time_flag, otif_flag, shelf_life_days, manufacturing_date, expiry_date,
    days_to_expiry_days, planned_receipt_date, actual_receipt_date, line_capacity_qty,
    line_changeover_hours, capacity_utilization_ratio)
  SELECT
    TRIM(record_id),
    TRIM(sku_id),
    STR_TO_DATE(LEFT(TRIM(month), 10), '%Y-%m-%d'),
    TRIM(sku_description),
    TRIM(product_group),
    TRIM(uom),
    IF(UPPER(TRIM(produced_inhouse)) = 'TRUE', 1, 0),
    NULLIF(TRIM(manufacturing_line), ''),
    NULLIF(TRIM(customer_priority), ''),
    NULLIF(TRIM(forecast_method), ''),
    CAST(NULLIF(base_monthly_demand, '') AS SIGNED),
    CAST(NULLIF(avg_monthly_demand_est, '') AS SIGNED),
    CAST(forecast_units AS SIGNED),
    CAST(actual_demand_units AS SIGNED),
    CAST(forecast_error_units AS SIGNED),
    CAST(absolute_error_units AS SIGNED),
    CAST(REPLACE(NULLIF(ape, ''), ',', '.') AS DECIMAL(12,6)),
    LEAST(CAST(actual_demand_units AS SIGNED),
          CAST(onhand_inventory_units AS SIGNED) + CAST(planned_receipts_units AS SIGNED)),
    CAST(actual_demand_units AS SIGNED)
      - LEAST(CAST(actual_demand_units AS SIGNED),
              CAST(onhand_inventory_units AS SIGNED) + CAST(planned_receipts_units AS SIGNED)),
    CAST(NULLIF(supplier_leadtime_days, '') AS SIGNED),
    CAST(NULLIF(transit_days, '') AS SIGNED),
    CAST(NULLIF(total_leadtime_days, '') AS SIGNED),
    CAST(NULLIF(safety_stock_units, '') AS SIGNED),
    CAST(NULLIF(safety_stock_z90_units, '') AS SIGNED),
    CAST(NULLIF(safety_stock_z95_units, '') AS SIGNED),
    CAST(NULLIF(safety_stock_z98_units, '') AS SIGNED),
    CAST(NULLIF(reorder_point_units, '') AS SIGNED),
    CAST(onhand_inventory_units AS SIGNED),
    CAST(NULLIF(planned_receipts_units, '') AS SIGNED),
    CAST(NULLIF(replenishment_order_units, '') AS SIGNED),
    CAST(NULLIF(production_plan_units, '') AS SIGNED),
    CAST(NULLIF(moq_units, '') AS SIGNED),
    CAST(REPLACE(unit_cost_usd, ',', '.') AS DECIMAL(12,4)),
    CAST(REPLACE(revenue_per_unit_usd, ',', '.') AS DECIMAL(12,4)),
    CAST(REPLACE(inventory_value_usd, ',', '.') AS DECIMAL(14,2)),
    CAST(REPLACE(holding_cost_pct_annual, ',', '.') AS DECIMAL(6,4)),
    CAST(REPLACE(holding_cost_usd_monthly, ',', '.') AS DECIMAL(14,4)),
    CAST(REPLACE(monthly_revenue_usd, ',', '.') AS DECIMAL(14,2)),
    CAST(REPLACE(NULLIF(expiry_value_usd, ''), ',', '.') AS DECIMAL(14,2)),
    CAST(REPLACE(NULLIF(days_of_inventory, ''), ',', '.') AS DECIMAL(10,1)),
    ROUND(CAST(REPLACE(fill_rate_pct, ',', '.') AS DECIMAL(10,4)) / 100, 4),
    CAST(stockout_flag AS SIGNED),
    CAST(slob_flag AS SIGNED),
    CAST(po_ontime_flag AS SIGNED),
    CAST(otif_approx_flag AS SIGNED),
    CAST(NULLIF(shelf_life_days, '') AS SIGNED),
    STR_TO_DATE(NULLIF(LEFT(TRIM(manufacturing_date), 10), ''), '%Y-%m-%d'),
    STR_TO_DATE(NULLIF(LEFT(TRIM(expiry_date), 10), ''), '%Y-%m-%d'),
    CAST(NULLIF(days_to_expiry, '') AS SIGNED),
    STR_TO_DATE(NULLIF(LEFT(TRIM(planned_receipt_date), 10), ''), '%Y-%m-%d'),
    STR_TO_DATE(NULLIF(LEFT(TRIM(actual_receipt_date), 10), ''), '%Y-%m-%d'),
    CAST(NULLIF(production_capacity_units_per_month, '') AS SIGNED),
    CAST(REPLACE(NULLIF(line_changeover_time_hrs, ''), ',', '.') AS DECIMAL(6,2)),
    ROUND(CAST(REPLACE(NULLIF(capacity_utilization_pct, ''), ',', '.') AS DECIMAL(10,4)) / 100, 4)
  FROM psa_demand_supply_raw;
  SET v_rows = ROW_COUNT();
  CALL sp_log_step(p_run_id, 2, 'PSA -> dwh_demand_supply', v_start, v_rows);
END$$

-- B.4 Dimensions: add new members; dim_product as SCD type 2 ---------------------
CREATE PROCEDURE sp_load_dimensions(IN p_run_id INT)
BEGIN
  DECLARE v_start DATETIME DEFAULT NOW();
  DECLARE v_rows INT DEFAULT 0;

  -- Calendar: new months only
  INSERT IGNORE INTO dim_calendar_month
  SELECT DISTINCT YEAR(d.month_start_date) * 100 + MONTH(d.month_start_date), d.month_start_date, LAST_DAY(d.month_start_date),
         MONTH(d.month_start_date), MONTHNAME(d.month_start_date), DATE_FORMAT(d.month_start_date, '%Y-%m'),
         QUARTER(d.month_start_date), CONCAT('Q', QUARTER(d.month_start_date)), YEAR(d.month_start_date)
  FROM dwh_demand_supply d JOIN tmp_batch_month b ON b.month_start_date = d.month_start_date;
  SET v_rows = v_rows + ROW_COUNT();

  -- Small dimensions: new codes only (type 1 – no history needed)
  INSERT INTO dim_forecast_method (forecast_method_code, method_family_name)
  SELECT DISTINCT d.forecast_method_name, 'Unclassified' FROM dwh_demand_supply d
  WHERE d.forecast_method_name IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM dim_forecast_method m WHERE m.forecast_method_code = d.forecast_method_name);
  SET v_rows = v_rows + ROW_COUNT();

  INSERT INTO dim_production_line (line_code, line_name, monthly_capacity_qty)
  SELECT d.line_code, REPLACE(d.line_code, '_', ' '), MAX(d.line_capacity_qty) FROM dwh_demand_supply d
  WHERE d.line_code IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM dim_production_line l WHERE l.line_code = d.line_code)
  GROUP BY d.line_code;
  SET v_rows = v_rows + ROW_COUNT();

  INSERT INTO dim_customer_priority (priority_level_code, priority_desc, sort_order_nbr)
  SELECT DISTINCT d.priority_level_code, 'New priority level', 50 FROM dwh_demand_supply d
  WHERE d.priority_level_code IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM dim_customer_priority r WHERE r.priority_level_code = d.priority_level_code);
  SET v_rows = v_rows + ROW_COUNT();

  -- dim_product SCD type 2
  -- (1) product attributes as delivered in this batch
  DROP TEMPORARY TABLE IF EXISTS tmp_product_batch;
  CREATE TEMPORARY TABLE tmp_product_batch (PRIMARY KEY (sku_nbr))
  SELECT d.sku_nbr, MIN(d.month_start_date) AS effective_date,
         MAX(d.sku_description) AS product_name, MAX(d.product_group_name) AS product_group_name,
         MAX(d.uom_code) AS uom_code, MAX(d.produced_inhouse_flag) AS produced_inhouse_flag,
         MAX(d.unit_cost_amount) AS unit_cost_amount, MAX(d.selling_price_amount) AS selling_price_amount,
         MAX(d.holding_cost_annual_ratio) AS holding_cost_annual_ratio, MAX(d.shelf_life_days) AS shelf_life_days,
         MAX(d.supplier_lead_time_days) AS supplier_lead_time_days, MAX(d.moq_qty) AS moq_qty,
         MAX(d.base_monthly_demand_qty) AS base_monthly_demand_qty
  FROM dwh_demand_supply d JOIN tmp_batch_month b ON b.month_start_date = d.month_start_date
  GROUP BY d.sku_nbr;

  -- (2) close the current version if a tracked attribute changed
  UPDATE dim_product p JOIN tmp_product_batch t ON t.sku_nbr = p.product_nbr AND p.dm_current_flag = 1
  SET p.dm_expiry_date = DATE_SUB(t.effective_date, INTERVAL 1 DAY), p.dm_current_flag = 0
  WHERE t.effective_date > p.dm_effective_date
    AND NOT (p.unit_cost_amount <=> t.unit_cost_amount AND p.selling_price_amount <=> t.selling_price_amount
             AND p.product_group_name <=> t.product_group_name AND p.produced_inhouse_flag <=> t.produced_inhouse_flag
             AND p.holding_cost_annual_ratio <=> t.holding_cost_annual_ratio AND p.supplier_lead_time_days <=> t.supplier_lead_time_days
             AND p.moq_qty <=> t.moq_qty AND p.shelf_life_days <=> t.shelf_life_days);
  SET v_rows = v_rows + ROW_COUNT();

  -- (3) insert a new current version for new SKUs and for SKUs closed in (2)
  INSERT INTO dim_product (product_nbr, dm_effective_date, dm_expiry_date, dm_current_flag, product_name,
    product_group_name, uom_code, sourcing_type_name, produced_inhouse_flag, unit_cost_amount, selling_price_amount,
    holding_cost_annual_ratio, shelf_life_days, supplier_lead_time_days, moq_qty, base_monthly_demand_qty)
  SELECT t.sku_nbr, t.effective_date, '9999-12-31', 1, t.product_name, t.product_group_name, t.uom_code,
         IF(t.produced_inhouse_flag = 1, 'In-house', 'Purchased'), t.produced_inhouse_flag, t.unit_cost_amount,
         t.selling_price_amount, t.holding_cost_annual_ratio, t.shelf_life_days, t.supplier_lead_time_days,
         t.moq_qty, t.base_monthly_demand_qty
  FROM tmp_product_batch t
  WHERE NOT EXISTS (SELECT 1 FROM dim_product p WHERE p.product_nbr = t.sku_nbr AND p.dm_current_flag = 1);
  SET v_rows = v_rows + ROW_COUNT();

  CALL sp_log_step(p_run_id, 3, 'Dimensions (new members, SCD 2)', v_start, v_rows);
END$$

-- B.5 Facts: delete + insert the months of this batch, rebuild YTD for their years
CREATE PROCEDURE sp_load_facts(IN p_run_id INT)
BEGIN
  DECLARE v_start DATETIME DEFAULT NOW();
  DECLARE v_rows INT DEFAULT 0;

  DELETE y FROM fact_inventory_snapshot_ytd y
  JOIN dim_calendar_month c ON c.calendar_month_key = y.snapshot_month_key
  WHERE c.year_nbr IN (SELECT YEAR(month_start_date) FROM tmp_batch_month);
  DELETE f FROM fact_demand_fulfillment f
  WHERE f.calendar_month_key IN (SELECT YEAR(month_start_date) * 100 + MONTH(month_start_date) FROM tmp_batch_month);
  DELETE i FROM fact_inventory_snapshot i
  WHERE i.snapshot_month_key IN (SELECT YEAR(month_start_date) * 100 + MONTH(month_start_date) FROM tmp_batch_month);

  -- Product lookup is point-in-time: the version valid in that month (SCD 2)
  INSERT INTO fact_demand_fulfillment
  SELECT COALESCE(c.calendar_month_key, -1), COALESCE(p.product_key, -1), COALESCE(m.forecast_method_key, -1),
         COALESCE(l.production_line_key, -1), COALESCE(r.customer_priority_key, -1), d.record_nbr,
         d.forecast_qty, d.actual_demand_qty, d.forecast_error_qty, d.absolute_error_qty, d.fulfilled_qty, d.unfulfilled_qty,
         d.revenue_amount, ROUND(d.unfulfilled_qty * d.selling_price_amount, 2), d.stockout_flag, d.otif_flag
  FROM dwh_demand_supply d
  JOIN tmp_batch_month b ON b.month_start_date = d.month_start_date
  LEFT JOIN dim_calendar_month    c ON c.month_start_date     = d.month_start_date
  LEFT JOIN dim_product           p ON p.product_nbr          = d.sku_nbr
                                   AND d.month_start_date BETWEEN p.dm_effective_date AND p.dm_expiry_date
  LEFT JOIN dim_forecast_method   m ON m.forecast_method_code = d.forecast_method_name
  LEFT JOIN dim_production_line   l ON l.line_code            = d.line_code
  LEFT JOIN dim_customer_priority r ON r.priority_level_code  = d.priority_level_code;
  SET v_rows = v_rows + ROW_COUNT();

  INSERT INTO fact_inventory_snapshot
  SELECT COALESCE(c.calendar_month_key, -1), COALESCE(p.product_key, -1), COALESCE(l.production_line_key, -1),
         d.on_hand_qty, d.planned_receipt_qty, d.safety_stock_qty, d.safety_stock_z90_qty, d.safety_stock_z95_qty,
         d.safety_stock_z98_qty, d.reorder_point_qty, d.replenishment_order_qty, d.production_plan_qty,
         d.inventory_value_amount, d.holding_cost_amount, d.expiry_value_amount, d.days_of_inventory_days,
         d.days_to_expiry_days, d.supplier_lead_time_days, d.transit_days, d.total_lead_time_days,
         DATEDIFF(d.actual_receipt_date, d.planned_receipt_date), d.capacity_utilization_ratio,
         d.line_changeover_hours, d.slob_flag, d.po_on_time_flag, IF(d.on_hand_qty < d.reorder_point_qty, 1, 0)
  FROM dwh_demand_supply d
  JOIN tmp_batch_month b ON b.month_start_date = d.month_start_date
  LEFT JOIN dim_calendar_month  c ON c.month_start_date = d.month_start_date
  LEFT JOIN dim_product         p ON p.product_nbr      = d.sku_nbr
                                 AND d.month_start_date BETWEEN p.dm_effective_date AND p.dm_expiry_date
  LEFT JOIN dim_production_line l ON l.line_code        = d.line_code;
  SET v_rows = v_rows + ROW_COUNT();

  -- YTD: running totals per product number (all versions) and year
  INSERT INTO fact_inventory_snapshot_ytd
  SELECT f.calendar_month_key, f.product_key, f.actual_demand_qty, f.unfulfilled_qty, i.holding_cost_amount,
         SUM(f.actual_demand_qty)   OVER w, SUM(f.unfulfilled_qty) OVER w,
         SUM(i.holding_cost_amount) OVER w, SUM(f.stockout_flag)   OVER w
  FROM fact_demand_fulfillment f
  JOIN fact_inventory_snapshot i ON i.snapshot_month_key = f.calendar_month_key AND i.product_key = f.product_key
  JOIN dim_calendar_month c      ON c.calendar_month_key = f.calendar_month_key
  JOIN dim_product p             ON p.product_key        = f.product_key
  WHERE c.year_nbr IN (SELECT YEAR(month_start_date) FROM tmp_batch_month)
  WINDOW w AS (PARTITION BY p.product_nbr, c.year_nbr ORDER BY f.calendar_month_key
               ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW);
  SET v_rows = v_rows + ROW_COUNT();

  CALL sp_log_step(p_run_id, 4, 'Facts (delete + insert per month)', v_start, v_rows);
END$$

-- B.6 Reconciliation for the months of this batch – stops the run on FAIL --------
CREATE PROCEDURE sp_reconcile(IN p_run_id INT)
BEGIN
  DECLARE v_start DATETIME DEFAULT NOW();
  DECLARE v_dwh_rows, v_fact_rows, v_inv_rows, v_unknown INT;
  DECLARE v_dwh_demand, v_fact_demand DECIMAL(18,2);

  SELECT COUNT(*), SUM(d.actual_demand_qty) INTO v_dwh_rows, v_dwh_demand
  FROM dwh_demand_supply d JOIN tmp_batch_month b ON b.month_start_date = d.month_start_date;
  SELECT COUNT(*), SUM(f.actual_demand_qty) INTO v_fact_rows, v_fact_demand
  FROM fact_demand_fulfillment f JOIN tmp_batch_month b ON f.calendar_month_key = YEAR(b.month_start_date) * 100 + MONTH(b.month_start_date);
  SELECT COUNT(*) INTO v_inv_rows
  FROM fact_inventory_snapshot i JOIN tmp_batch_month b ON i.snapshot_month_key = YEAR(b.month_start_date) * 100 + MONTH(b.month_start_date);
  SELECT COUNT(*) INTO v_unknown FROM fact_demand_fulfillment
  WHERE calendar_month_key = -1 OR product_key = -1 OR forecast_method_key = -1
     OR production_line_key = -1 OR customer_priority_key = -1;

  INSERT INTO ctl_dq_check_result (run_id, check_nbr, check_name, expected_text, actual_value, status_code) VALUES
  (p_run_id, 7,  'Rows DWH minus demand fact',    '= 0', v_dwh_rows - v_fact_rows,     IF(v_dwh_rows = v_fact_rows, 'PASS', 'FAIL')),
  (p_run_id, 8,  'Rows DWH minus inventory fact', '= 0', v_dwh_rows - v_inv_rows,      IF(v_dwh_rows = v_inv_rows, 'PASS', 'FAIL')),
  (p_run_id, 9,  'Demand DWH minus demand fact',  '= 0', v_dwh_demand - v_fact_demand, IF(v_dwh_demand = v_fact_demand, 'PASS', 'FAIL')),
  (p_run_id, 10, 'Fact rows on Unknown member',   '= 0', v_unknown,                    IF(v_unknown = 0, 'PASS', 'WARN'));

  IF v_dwh_rows <> v_fact_rows OR v_dwh_rows <> v_inv_rows OR v_dwh_demand <> v_fact_demand THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Reconciliation failed - see ctl_dq_check_result';
  END IF;
  CALL sp_log_step(p_run_id, 5, 'Reconciliation', v_start, v_dwh_rows);
END$$

-- B.7 Orchestrator: one call runs the whole monthly ETL ---------------------------
CREATE PROCEDURE sp_run_etl(IN p_source_file_name VARCHAR(200))
BEGIN
  DECLARE v_run_id INT;
  DECLARE v_months INT;
  DECLARE v_start DATETIME;
  DECLARE v_msg VARCHAR(500);
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    ROLLBACK;
    UPDATE ctl_etl_run SET end_ts = NOW(), status_code = 'FAILED', message_text = LEFT(v_msg, 500) WHERE run_id = v_run_id;
    SELECT v_run_id AS run_id, 'FAILED' AS status_code, v_msg AS message_text;
  END;

  INSERT INTO ctl_etl_run (source_file_name, start_ts, status_code) VALUES (p_source_file_name, NOW(), 'RUNNING');
  SET v_run_id = LAST_INSERT_ID();

  -- months contained in the new file = the batch
  DROP TEMPORARY TABLE IF EXISTS tmp_batch_month;
  CREATE TEMPORARY TABLE tmp_batch_month (PRIMARY KEY (month_start_date))
  SELECT DISTINCT STR_TO_DATE(LEFT(TRIM(month), 10), '%Y-%m-%d') AS month_start_date
  FROM psa_demand_supply_raw WHERE STR_TO_DATE(LEFT(TRIM(month), 10), '%Y-%m-%d') IS NOT NULL;
  SELECT COUNT(*) INTO v_months FROM tmp_batch_month;

  -- step 1: data quality (results are kept even if the run stops)
  SET v_start = NOW();
  CALL sp_dq_checks(v_run_id);
  CALL sp_log_step(v_run_id, 1, 'Data quality checks on PSA', v_start, NULL);

  -- steps 2-5 in one transaction: all or nothing
  START TRANSACTION;
  CALL sp_load_dwh(v_run_id);
  CALL sp_load_dimensions(v_run_id);
  CALL sp_load_facts(v_run_id);
  CALL sp_reconcile(v_run_id);
  COMMIT;

  UPDATE ctl_etl_run SET end_ts = NOW(), status_code = 'SUCCESS', month_count = v_months,
         message_text = CONCAT(v_months, ' month(s) loaded') WHERE run_id = v_run_id;
  SELECT r.run_id, r.status_code, r.month_count, r.message_text, TIMESTAMPDIFF(SECOND, r.start_ts, r.end_ts) AS duration_sec
  FROM ctl_etl_run r WHERE r.run_id = v_run_id;
END$$

DELIMITER ;


-- **********************************************************************************
-- C. Analytics views
-- ----------------------------------------------------------------------------------

-- C.1 ABC classification by revenue
CREATE OR REPLACE VIEW kpi_abc_classification_vw AS
WITH r AS (
  SELECT p.product_nbr, MAX(p.product_group_name) AS product_group_name,
         SUM(f.revenue_amount) AS revenue_amount, SUM(f.revenue_at_risk_amount) AS revenue_at_risk_amount,
         SUM(f.fulfilled_qty) / SUM(f.actual_demand_qty) AS fill_rate_ratio, AVG(f.stockout_flag) AS stockout_ratio
  FROM fact_demand_fulfillment f JOIN dim_product p ON p.product_key = f.product_key
  GROUP BY p.product_nbr),
c AS (
  SELECT r.*, SUM(revenue_amount) OVER (ORDER BY revenue_amount DESC ROWS UNBOUNDED PRECEDING)
              / SUM(revenue_amount) OVER () AS cumulative_share_ratio
  FROM r)
SELECT product_nbr, product_group_name, ROUND(revenue_amount, 2) AS revenue_amount,
       ROUND(cumulative_share_ratio * 100, 2) AS cumulative_share_pct,
       CASE WHEN cumulative_share_ratio <= 0.80 THEN 'A' WHEN cumulative_share_ratio <= 0.95 THEN 'B' ELSE 'C' END AS abc_class_code,
       ROUND(fill_rate_ratio * 100, 2) AS fill_rate_pct, ROUND(stockout_ratio * 100, 2) AS stockout_rate_pct,
       ROUND(revenue_at_risk_amount, 2) AS revenue_at_risk_amount
FROM c;

-- C.2 Reorder point check, latest month
CREATE OR REPLACE VIEW kpi_reorder_point_check_vw AS
SELECT p.product_nbr, p.product_group_name, p.sourcing_type_name, c.month_label,
       i.on_hand_qty, i.planned_receipt_qty, i.safety_stock_qty, i.reorder_point_qty, i.total_lead_time_days,
       i.on_hand_qty + i.planned_receipt_qty - i.reorder_point_qty AS cover_vs_rop_qty,
       CASE WHEN i.on_hand_qty < i.safety_stock_qty THEN '1 Below safety stock'
            WHEN i.on_hand_qty < i.reorder_point_qty THEN '2 Below reorder point'
            ELSE '3 OK' END AS replenishment_status_code
FROM fact_inventory_snapshot i
JOIN dim_product p        ON p.product_key = i.product_key
JOIN dim_calendar_month c ON c.calendar_month_key = i.snapshot_month_key
WHERE i.snapshot_month_key = (SELECT MAX(snapshot_month_key) FROM fact_inventory_snapshot);

-- C.3 Safety stock scenarios per product group, latest month
CREATE OR REPLACE VIEW kpi_safety_stock_group_vw AS
SELECT p.product_group_name,
       SUM(i.safety_stock_qty) AS current_qty, SUM(i.safety_stock_z90_qty) AS z90_qty,
       SUM(i.safety_stock_z95_qty) AS z95_qty, SUM(i.safety_stock_z98_qty) AS z98_qty,
       ROUND(SUM(i.safety_stock_qty * p.unit_cost_amount), 2)     AS current_value_amount,
       ROUND(SUM(i.safety_stock_z90_qty * p.unit_cost_amount), 2) AS z90_value_amount,
       ROUND(SUM(i.safety_stock_z95_qty * p.unit_cost_amount), 2) AS z95_value_amount,
       ROUND(SUM(i.safety_stock_z98_qty * p.unit_cost_amount), 2) AS z98_value_amount,
       ROUND(SUM((i.safety_stock_z98_qty - i.safety_stock_qty) * p.unit_cost_amount * p.holding_cost_annual_ratio), 2) AS z98_extra_holding_cost_year_amount
FROM fact_inventory_snapshot i JOIN dim_product p ON p.product_key = i.product_key
WHERE i.snapshot_month_key = (SELECT MAX(snapshot_month_key) FROM fact_inventory_snapshot)
GROUP BY p.product_group_name;

-- C.4 KPI status per month against dim_kpi_definition (red / amber / green)
CREATE OR REPLACE VIEW kpi_status_monthly_vw AS
SELECT m.calendar_month_key, m.month_label, k.kpi_code, k.kpi_name, k.unit_code, k.target_value,
       CASE k.kpi_code WHEN 'KPI_01_WMAPE' THEN m.a1_wmape_pct WHEN 'KPI_02_BIAS' THEN m.a2_bias_pct
                       WHEN 'KPI_03_FILLRATE' THEN m.b1_fill_rate_pct WHEN 'KPI_04_STOCKOUT' THEN m.b2_stockout_rate_pct
                       WHEN 'KPI_05_DOI' THEN m.c1_days_of_inventory WHEN 'KPI_06_SLOB' THEN m.c2_slob_value_amount
                       WHEN 'KPI_07_REV_AT_RISK' THEN m.d1_revenue_at_risk_amount END AS actual_value
FROM kpi_monthly_vw m CROSS JOIN dim_kpi_definition k;


-- **********************************************************************************
-- D. How to run, re-run and test
-- ----------------------------------------------------------------------------------
-- D.1 Monthly run (use run_etl_v2.sql or select these lines):
--
--   TRUNCATE TABLE psa_demand_supply_raw;
--   LOAD DATA INFILE 'C:/ProgramData/MySQL/MySQL Server 8.4/Uploads/demand_supply_planning.csv'
--   INTO TABLE psa_demand_supply_raw FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
--   LINES TERMINATED BY '\r\n' IGNORE 1 LINES;
--   CALL sp_run_etl('demand_supply_planning.csv');
--
-- D.2 Look at the logs:
--   SELECT * FROM ctl_etl_run ORDER BY run_id DESC;
--   SELECT * FROM ctl_etl_step_log WHERE run_id = (SELECT MAX(run_id) FROM ctl_etl_run);
--   SELECT * FROM ctl_dq_check_result WHERE run_id = (SELECT MAX(run_id) FROM ctl_etl_run);
--
-- D.3 Verify tables:
--   SELECT * FROM kpi_overview_vw;
--   SELECT * FROM kpi_monthly_vw ORDER BY calendar_month_key;
--   SELECT * FROM kpi_abc_classification_vw ORDER BY revenue_amount DESC;
--   SELECT * FROM kpi_reorder_point_check_vw ORDER BY replenishment_status_code;
--   SELECT * FROM kpi_safety_stock_group_vw;
--   SELECT * FROM kpi_status_monthly_vw WHERE kpi_code = 'KPI_01_WMAPE';
-- ==================================================================================

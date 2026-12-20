-- ==================================================================================
-- Insight Architects · Group 2 · Data Warehousing & BI (HFU, WS 2026/27)
-- File: insight_architects_load_dataset_V2.0.sql      Target: MySQL 8.4 / Workbench
-- ----------------------------------------------------------------------------------
-- Creates the full schema from scratch with proper naming convention:
--   dim_   = dimension tables
--   fact_  = fact tables
--   psa_   = persistent staging area
--   dwh_   = data warehouse staging
--   ctl_   = control / logging tables
--   kpi_   = KPI views
--
-- HOW TO RUN: open in Workbench → Ctrl+Shift+Enter (run all).
-- Then run insight_architects_etl_procedures_V2.0.sql,
-- then run_etl_v2.sql to load data.
-- ==================================================================================

-- 1. CREATE DATABASE
DROP DATABASE IF EXISTS db_demand_supply;
CREATE DATABASE db_demand_supply CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE db_demand_supply;
SET SQL_SAFE_UPDATES = 0;


-- **********************************************************************************
-- 2. PSA – Persistent Staging Area (all columns as VARCHAR from CSV)
-- ----------------------------------------------------------------------------------
CREATE TABLE psa_demand_supply_raw (
  record_id                          VARCHAR(50),
  month                              VARCHAR(30),
  sku_id                             VARCHAR(30),
  sku_description                    VARCHAR(200),
  product_group                      VARCHAR(100),
  uom                                VARCHAR(20),
  base_monthly_demand                VARCHAR(30),
  avg_monthly_demand_est             VARCHAR(30),
  forecast_method                    VARCHAR(100),
  forecast_units                     VARCHAR(30),
  actual_demand_units                VARCHAR(30),
  forecast_error_units               VARCHAR(30),
  absolute_error_units               VARCHAR(30),
  ape                                VARCHAR(30),
  supplier_leadtime_days             VARCHAR(30),
  transit_days                       VARCHAR(30),
  total_leadtime_days                VARCHAR(30),
  safety_stock_units                 VARCHAR(30),
  reorder_point_units                VARCHAR(30),
  onhand_inventory_units             VARCHAR(30),
  planned_receipts_units             VARCHAR(30),
  replenishment_order_units          VARCHAR(30),
  production_plan_units              VARCHAR(30),
  moq_units                          VARCHAR(30),
  unit_cost_usd                      VARCHAR(30),
  inventory_value_usd                VARCHAR(30),
  days_of_inventory                  VARCHAR(30),
  fill_rate_pct                      VARCHAR(30),
  stockout_flag                      VARCHAR(10),
  slob_flag                          VARCHAR(10),
  produced_inhouse                   VARCHAR(10),
  shelf_life_days                    VARCHAR(30),
  manufacturing_date                 VARCHAR(30),
  expiry_date                        VARCHAR(30),
  days_to_expiry                     VARCHAR(30),
  holding_cost_pct_annual            VARCHAR(30),
  holding_cost_usd_monthly           VARCHAR(30),
  planned_receipt_date               VARCHAR(30),
  actual_receipt_date                VARCHAR(30),
  po_ontime_flag                     VARCHAR(10),
  customer_priority                  VARCHAR(30),
  revenue_per_unit_usd               VARCHAR(30),
  monthly_revenue_usd                VARCHAR(30),
  manufacturing_line                 VARCHAR(50),
  production_capacity_units_per_month VARCHAR(30),
  line_changeover_time_hrs           VARCHAR(30),
  safety_stock_z90_units             VARCHAR(30),
  safety_stock_z95_units             VARCHAR(30),
  safety_stock_z98_units             VARCHAR(30),
  otif_approx_flag                   VARCHAR(10),
  capacity_utilization_pct           VARCHAR(30),
  expiry_value_usd                   VARCHAR(30)
) ENGINE=InnoDB;


-- **********************************************************************************
-- 3. DWH – Data Warehouse staging (typed, cleaned data)
-- ----------------------------------------------------------------------------------
CREATE TABLE dwh_demand_supply (
  record_nbr                   VARCHAR(50)    NOT NULL,
  sku_nbr                      VARCHAR(30)    NOT NULL,
  month_start_date             DATE           NOT NULL,
  sku_description              VARCHAR(200),
  product_group_name           VARCHAR(100),
  uom_code                     VARCHAR(20),
  produced_inhouse_flag        TINYINT,
  line_code                    VARCHAR(50),
  priority_level_code          VARCHAR(30),
  forecast_method_name         VARCHAR(100),
  base_monthly_demand_qty      INT,
  avg_monthly_demand_est_qty   INT,
  forecast_qty                 INT,
  actual_demand_qty            INT,
  forecast_error_qty           INT,
  absolute_error_qty           INT,
  ape_ratio                    DECIMAL(12,6),
  fulfilled_qty                INT,
  unfulfilled_qty              INT,
  supplier_lead_time_days      INT,
  transit_days                 INT,
  total_lead_time_days         INT,
  safety_stock_qty             INT,
  safety_stock_z90_qty         INT,
  safety_stock_z95_qty         INT,
  safety_stock_z98_qty         INT,
  reorder_point_qty            INT,
  on_hand_qty                  INT,
  planned_receipt_qty          INT,
  replenishment_order_qty      INT,
  production_plan_qty          INT,
  moq_qty                      INT,
  unit_cost_amount             DECIMAL(12,4),
  selling_price_amount         DECIMAL(12,4),
  inventory_value_amount       DECIMAL(14,2),
  holding_cost_annual_ratio    DECIMAL(6,4),
  holding_cost_amount          DECIMAL(14,4),
  revenue_amount               DECIMAL(14,2),
  expiry_value_amount          DECIMAL(14,2),
  days_of_inventory_days       DECIMAL(10,1),
  fill_rate_ratio              DECIMAL(10,4),
  stockout_flag                TINYINT,
  slob_flag                    TINYINT,
  po_on_time_flag              TINYINT,
  otif_flag                    TINYINT,
  shelf_life_days              INT,
  manufacturing_date           DATE,
  expiry_date                  DATE,
  days_to_expiry_days          INT,
  planned_receipt_date         DATE,
  actual_receipt_date          DATE,
  line_capacity_qty            INT,
  line_changeover_hours        DECIMAL(6,2),
  capacity_utilization_ratio   DECIMAL(10,4),
  CONSTRAINT dwh_demand_supply_pk PRIMARY KEY (record_nbr)
) ENGINE=InnoDB;


-- **********************************************************************************
-- 4. DIMENSION TABLES (dim_ prefix)
-- ----------------------------------------------------------------------------------

-- 4.1 dim_calendar_month
CREATE TABLE dim_calendar_month (
  calendar_month_key   INT          NOT NULL,
  month_start_date     DATE         NOT NULL,
  month_end_date       DATE         NOT NULL,
  month_nbr            TINYINT      NOT NULL,
  month_name           VARCHAR(20)  NOT NULL,
  month_label          VARCHAR(7)   NOT NULL,       -- e.g. 2024-11
  quarter_nbr          TINYINT      NOT NULL,
  quarter_label        VARCHAR(2)   NOT NULL,       -- e.g. Q4
  year_nbr             SMALLINT     NOT NULL,
  CONSTRAINT dim_calendar_month_pk PRIMARY KEY (calendar_month_key)
) ENGINE=InnoDB;

-- 4.2 dim_product (SCD Type 2)
CREATE TABLE dim_product (
  product_key                INT           NOT NULL AUTO_INCREMENT,
  product_nbr                VARCHAR(30)   NOT NULL,
  dm_effective_date          DATE          NOT NULL,
  dm_expiry_date             DATE          NOT NULL DEFAULT '9999-12-31',
  dm_current_flag            TINYINT       NOT NULL DEFAULT 1,
  product_name               VARCHAR(200),
  product_group_name         VARCHAR(100),
  uom_code                   VARCHAR(20),
  sourcing_type_name         VARCHAR(30),
  produced_inhouse_flag      TINYINT,
  unit_cost_amount           DECIMAL(12,4),
  selling_price_amount       DECIMAL(12,4),
  holding_cost_annual_ratio  DECIMAL(6,4),
  shelf_life_days            INT,
  supplier_lead_time_days    INT,
  moq_qty                    INT,
  base_monthly_demand_qty    INT,
  CONSTRAINT dim_product_pk PRIMARY KEY (product_key),
  INDEX dim_product_bk (product_nbr, dm_current_flag)
) ENGINE=InnoDB;

-- 4.3 dim_forecast_method
CREATE TABLE dim_forecast_method (
  forecast_method_key   INT          NOT NULL AUTO_INCREMENT,
  forecast_method_code  VARCHAR(100) NOT NULL,
  method_family_name    VARCHAR(60),
  CONSTRAINT dim_forecast_method_pk PRIMARY KEY (forecast_method_key),
  CONSTRAINT dim_forecast_method_ak1 UNIQUE (forecast_method_code)
) ENGINE=InnoDB;

-- 4.4 dim_production_line
CREATE TABLE dim_production_line (
  production_line_key    INT          NOT NULL AUTO_INCREMENT,
  line_code              VARCHAR(50)  NOT NULL,
  line_name              VARCHAR(100),
  monthly_capacity_qty   INT,
  CONSTRAINT dim_production_line_pk PRIMARY KEY (production_line_key),
  CONSTRAINT dim_production_line_ak1 UNIQUE (line_code)
) ENGINE=InnoDB;

-- 4.5 dim_customer_priority
CREATE TABLE dim_customer_priority (
  customer_priority_key   INT          NOT NULL AUTO_INCREMENT,
  priority_level_code     VARCHAR(30)  NOT NULL,
  priority_desc           VARCHAR(100),
  sort_order_nbr          INT,
  CONSTRAINT dim_customer_priority_pk PRIMARY KEY (customer_priority_key),
  CONSTRAINT dim_customer_priority_ak1 UNIQUE (priority_level_code)
) ENGINE=InnoDB;

-- 4.6 dim_kpi_definition
CREATE TABLE dim_kpi_definition (
  kpi_definition_key     INT           NOT NULL AUTO_INCREMENT,
  kpi_code               VARCHAR(30)   NOT NULL,
  kpi_name               VARCHAR(100)  NOT NULL,
  unit_code              VARCHAR(10),
  direction_code         VARCHAR(10),
  target_value           DECIMAL(14,2),
  tolerance_limit_value  DECIMAL(14,2),
  band_low_value         DECIMAL(14,2),
  band_high_value        DECIMAL(14,2),
  escalation_rule_desc   VARCHAR(300),
  owner_name             VARCHAR(100),
  CONSTRAINT dim_kpi_definition_pk  PRIMARY KEY (kpi_definition_key),
  CONSTRAINT dim_kpi_definition_ak1 UNIQUE (kpi_code)
) ENGINE=InnoDB;

INSERT INTO dim_kpi_definition (kpi_code, kpi_name, unit_code, direction_code, target_value, tolerance_limit_value, band_low_value, band_high_value, escalation_rule_desc, owner_name) VALUES
('KPI_01_WMAPE',       'Weighted MAPE',      '%',    'LOWER',  15.00, 17.00, NULL,  NULL,  '> 17% for 2 consecutive periods: S&OP review, audit forecast models', 'Lead Demand Planner'),
('KPI_02_BIAS',        'Forecast bias',      '%',    'BAND',    0.00, NULL, -5.00,  5.00,  '< -10% or > +10% for 2 periods: S&OP demand review',                 'Demand Planning Manager'),
('KPI_03_FILLRATE',    'Weighted fill rate', '%',    'HIGHER', 95.00, 93.00, NULL,  NULL,  '< 93%: inventory reallocation and expedited supplier orders',          'Fulfillment & Logistics Manager'),
('KPI_04_STOCKOUT',    'Stockout rate',      '%',    'LOWER',   3.00,  4.50, NULL,  NULL,  '> 4.5%: emergency safety stock review with procurement',             'Inventory Control Lead'),
('KPI_05_DOI',         'Days of inventory',  'days', 'BAND',   45.00, NULL, 40.00, 50.00,  '> 55 days: holding cost mitigation; < 35 days: replenishment alert',   'Financial Controller / Supply Chain Analyst'),
('KPI_06_SLOB',        'SLOB value',         'USD',  'LOWER', 50000.00, 60000.00, NULL, NULL, '> $60,000: liquidation, scrap write-off or promotion',              'Risk & Working Capital Manager'),
('KPI_07_REV_AT_RISK', 'Revenue at risk',    'USD',  'LOWER', 20000.00, 25000.00, NULL, NULL, '> $25,000 per month: executive S&OP escalation',                     'Head of Commercial S&OP');


-- **********************************************************************************
-- 5. FACT TABLES (fact_ prefix)
-- ----------------------------------------------------------------------------------

-- 5.1 fact_demand_fulfillment
CREATE TABLE fact_demand_fulfillment (
  calendar_month_key     INT            NOT NULL,
  product_key            INT            NOT NULL,
  forecast_method_key    INT            NOT NULL,
  production_line_key    INT            NOT NULL,
  customer_priority_key  INT            NOT NULL,
  record_nbr             VARCHAR(50)    NOT NULL,
  forecast_qty           INT,
  actual_demand_qty      INT,
  forecast_error_qty     INT,
  absolute_error_qty     INT,
  fulfilled_qty          INT,
  unfulfilled_qty        INT,
  revenue_amount         DECIMAL(14,2),
  revenue_at_risk_amount DECIMAL(14,2),
  stockout_flag          TINYINT,
  otif_flag              TINYINT,
  CONSTRAINT fact_demand_fulfillment_pk PRIMARY KEY (calendar_month_key, product_key, record_nbr),
  CONSTRAINT fact_demand_fulfillment_fk1 FOREIGN KEY (calendar_month_key)    REFERENCES dim_calendar_month (calendar_month_key),
  CONSTRAINT fact_demand_fulfillment_fk2 FOREIGN KEY (product_key)           REFERENCES dim_product (product_key),
  CONSTRAINT fact_demand_fulfillment_fk3 FOREIGN KEY (forecast_method_key)   REFERENCES dim_forecast_method (forecast_method_key),
  CONSTRAINT fact_demand_fulfillment_fk4 FOREIGN KEY (production_line_key)   REFERENCES dim_production_line (production_line_key),
  CONSTRAINT fact_demand_fulfillment_fk5 FOREIGN KEY (customer_priority_key) REFERENCES dim_customer_priority (customer_priority_key)
) ENGINE=InnoDB;

-- 5.2 fact_inventory_snapshot
CREATE TABLE fact_inventory_snapshot (
  snapshot_month_key         INT            NOT NULL,
  product_key                INT            NOT NULL,
  production_line_key        INT            NOT NULL,
  on_hand_qty                INT,
  planned_receipt_qty        INT,
  safety_stock_qty           INT,
  safety_stock_z90_qty       INT,
  safety_stock_z95_qty       INT,
  safety_stock_z98_qty       INT,
  reorder_point_qty          INT,
  replenishment_order_qty    INT,
  production_plan_qty        INT,
  inventory_value_amount     DECIMAL(14,2),
  holding_cost_amount        DECIMAL(14,4),
  expiry_value_amount        DECIMAL(14,2),
  days_of_inventory_days     DECIMAL(10,1),
  days_to_expiry_days        INT,
  supplier_lead_time_days    INT,
  transit_days               INT,
  total_lead_time_days       INT,
  delivery_delay_days        INT,
  capacity_utilization_ratio DECIMAL(10,4),
  line_changeover_hours      DECIMAL(6,2),
  slob_flag                  TINYINT,
  po_on_time_flag            TINYINT,
  below_reorder_point_flag   TINYINT,
  CONSTRAINT fact_inventory_snapshot_pk PRIMARY KEY (snapshot_month_key, product_key),
  CONSTRAINT fact_inventory_snapshot_fk1 FOREIGN KEY (snapshot_month_key)  REFERENCES dim_calendar_month (calendar_month_key),
  CONSTRAINT fact_inventory_snapshot_fk2 FOREIGN KEY (product_key)         REFERENCES dim_product (product_key),
  CONSTRAINT fact_inventory_snapshot_fk3 FOREIGN KEY (production_line_key) REFERENCES dim_production_line (production_line_key)
) ENGINE=InnoDB;

-- 5.3 fact_inventory_snapshot_ytd
CREATE TABLE fact_inventory_snapshot_ytd (
  snapshot_month_key       INT            NOT NULL,
  product_key              INT            NOT NULL,
  actual_demand_qty        INT,
  unfulfilled_qty          INT,
  holding_cost_amount      DECIMAL(14,4),
  ytd_actual_demand_qty    INT,
  ytd_unfulfilled_qty      INT,
  ytd_holding_cost_amount  DECIMAL(14,4),
  ytd_stockout_count       INT,
  CONSTRAINT fact_inventory_snapshot_ytd_pk PRIMARY KEY (snapshot_month_key, product_key),
  CONSTRAINT fact_inventory_snapshot_ytd_fk1 FOREIGN KEY (snapshot_month_key) REFERENCES dim_calendar_month (calendar_month_key),
  CONSTRAINT fact_inventory_snapshot_ytd_fk2 FOREIGN KEY (product_key)        REFERENCES dim_product (product_key)
) ENGINE=InnoDB;


-- **********************************************************************************
-- 6. KPI VIEWS
-- ----------------------------------------------------------------------------------

-- 6.1 Overview KPIs (all months aggregated)
CREATE OR REPLACE VIEW kpi_overview_vw AS
SELECT
  ROUND(SUM(f.absolute_error_qty) / NULLIF(SUM(f.actual_demand_qty), 0) * 100, 2) AS a1_wmape_pct,
  ROUND(SUM(f.forecast_error_qty) / NULLIF(SUM(f.actual_demand_qty), 0) * 100, 2) AS a2_bias_pct,
  ROUND(SUM(f.fulfilled_qty) / NULLIF(SUM(f.actual_demand_qty), 0) * 100, 2)      AS b1_fill_rate_pct,
  ROUND(SUM(f.stockout_flag) / NULLIF(COUNT(*), 0) * 100, 2)                      AS b2_stockout_rate_pct,
  ROUND(SUM(f.revenue_amount), 2)                                                  AS total_revenue_amount,
  ROUND(SUM(f.revenue_at_risk_amount), 2)                                          AS total_revenue_at_risk_amount,
  COUNT(DISTINCT f.calendar_month_key)                                              AS month_count
FROM fact_demand_fulfillment f;

-- 6.2 Monthly KPIs
CREATE OR REPLACE VIEW kpi_monthly_vw AS
SELECT
  c.calendar_month_key, c.month_label, c.quarter_label, c.year_nbr,
  ROUND(SUM(f.absolute_error_qty) / NULLIF(SUM(f.actual_demand_qty), 0) * 100, 2) AS a1_wmape_pct,
  ROUND(SUM(f.forecast_error_qty) / NULLIF(SUM(f.actual_demand_qty), 0) * 100, 2) AS a2_bias_pct,
  ROUND(SUM(f.fulfilled_qty) / NULLIF(SUM(f.actual_demand_qty), 0) * 100, 2)      AS b1_fill_rate_pct,
  ROUND(SUM(f.stockout_flag) / NULLIF(COUNT(*), 0) * 100, 2)                      AS b2_stockout_rate_pct,
  ROUND(SUM(f.revenue_amount), 2)                                                  AS d1_revenue_amount,
  ROUND(SUM(f.revenue_at_risk_amount), 2)                                          AS d1_revenue_at_risk_amount,
  (SELECT ROUND(SUM(inv.inventory_value_amount), 2)
     FROM fact_inventory_snapshot inv WHERE inv.snapshot_month_key = c.calendar_month_key) AS c1_inventory_value_amount,
  (SELECT ROUND(AVG(inv.days_of_inventory_days), 1)
     FROM fact_inventory_snapshot inv WHERE inv.snapshot_month_key = c.calendar_month_key) AS c1_days_of_inventory,
  (SELECT ROUND(SUM(CASE WHEN inv.slob_flag = 1 THEN inv.inventory_value_amount ELSE 0 END), 2)
     FROM fact_inventory_snapshot inv WHERE inv.snapshot_month_key = c.calendar_month_key) AS c2_slob_value_amount,
  (SELECT ROUND(SUM(inv.holding_cost_amount), 2)
     FROM fact_inventory_snapshot inv WHERE inv.snapshot_month_key = c.calendar_month_key) AS c3_holding_cost_amount
FROM fact_demand_fulfillment f
JOIN dim_calendar_month c ON c.calendar_month_key = f.calendar_month_key
GROUP BY c.calendar_month_key, c.month_label, c.quarter_label, c.year_nbr;

-- 6.3 KPIs by forecast method
CREATE OR REPLACE VIEW kpi_forecast_method_vw AS
SELECT
  m.forecast_method_code,
  ROUND(SUM(f.absolute_error_qty) / NULLIF(SUM(f.actual_demand_qty), 0) * 100, 2) AS a1_wmape_pct,
  ROUND(SUM(f.forecast_error_qty) / NULLIF(SUM(f.actual_demand_qty), 0) * 100, 2) AS a2_bias_pct,
  COUNT(DISTINCT f.product_key) AS sku_count
FROM fact_demand_fulfillment f
JOIN dim_forecast_method m ON m.forecast_method_key = f.forecast_method_key
GROUP BY m.forecast_method_code;

-- 6.4 KPIs by product group
CREATE OR REPLACE VIEW kpi_product_group_vw AS
SELECT
  p.product_group_name,
  ROUND(SUM(f.absolute_error_qty) / NULLIF(SUM(f.actual_demand_qty), 0) * 100, 2) AS a1_wmape_pct,
  ROUND(SUM(f.stockout_flag) / NULLIF(COUNT(*), 0) * 100, 2)                      AS b2_stockout_rate_pct,
  ROUND(SUM(f.revenue_amount), 2)                                                  AS total_revenue_amount,
  ROUND(SUM(f.revenue_at_risk_amount), 2)                                          AS total_revenue_at_risk_amount,
  COUNT(DISTINCT p.product_nbr) AS sku_count
FROM fact_demand_fulfillment f
JOIN dim_product p ON p.product_key = f.product_key
GROUP BY p.product_group_name;

-- 6.5 Supply KPIs
CREATE OR REPLACE VIEW kpi_supply_vw AS
SELECT
  p.sourcing_type_name, l.line_code,
  ROUND(AVG(i.capacity_utilization_ratio) * 100, 2) AS avg_capacity_utilization_pct,
  ROUND(AVG(i.line_changeover_hours), 2)             AS avg_changeover_hours,
  ROUND(SUM(i.po_on_time_flag) / NULLIF(COUNT(*), 0) * 100, 2) AS po_on_time_pct,
  SUM(i.below_reorder_point_flag) AS below_rop_count
FROM fact_inventory_snapshot i
JOIN dim_product p         ON p.product_key = i.product_key
JOIN dim_production_line l ON l.production_line_key = i.production_line_key
GROUP BY p.sourcing_type_name, l.line_code;

-- 6.6 Safety stock scenario view
CREATE OR REPLACE VIEW kpi_safety_stock_scenario_vw AS
SELECT
  p.product_group_name,
  SUM(i.safety_stock_qty)     AS current_qty,
  SUM(i.safety_stock_z90_qty) AS z90_qty,
  SUM(i.safety_stock_z95_qty) AS z95_qty,
  SUM(i.safety_stock_z98_qty) AS z98_qty,
  ROUND(SUM(i.safety_stock_qty     * p.unit_cost_amount), 2) AS current_value_amount,
  ROUND(SUM(i.safety_stock_z90_qty * p.unit_cost_amount), 2) AS z90_value_amount,
  ROUND(SUM(i.safety_stock_z95_qty * p.unit_cost_amount), 2) AS z95_value_amount,
  ROUND(SUM(i.safety_stock_z98_qty * p.unit_cost_amount), 2) AS z98_value_amount,
  ROUND(SUM((i.safety_stock_z98_qty - i.safety_stock_qty) * p.unit_cost_amount * p.holding_cost_annual_ratio), 2) AS z98_extra_holding_cost_year_amount
FROM fact_inventory_snapshot i
JOIN dim_product p ON p.product_key = i.product_key
WHERE i.snapshot_month_key = (SELECT MAX(snapshot_month_key) FROM fact_inventory_snapshot)
GROUP BY p.product_group_name;


-- ==================================================================================
-- Done. Next: run insight_architects_etl_procedures_V2.0.sql, then run_etl_v2.sql
-- ==================================================================================

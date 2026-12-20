Insight Architects — Demand & Supply Planning DWH & BI

HFU Data Warehousing & Business Intelligence Project — Group 2 (WiSe 2026/27)

Presented to: Prof. Dr. Monika Frey Luxemburger

Project Overview

A data warehouse and business intelligence solution for an industrial chemical company's demand and supply planning operations. The system centralizes forecasting, inventory, and fulfillment data into a star-schema data warehouse built on MySQL, with interactive dashboards in Power BI Desktop.

Architecture
Layer	Technology
Source Data	CSV (1,000 records, 42 columns)
Database	MySQL 8.0
DWH Design	Kimball Star Schema
ETL	MySQL Stored Procedures
BI Tool	Microsoft Power BI Desktop
Star Schema
Dimension Tables (dim_): dim_calendar_month, dim_product (SCD Type 2), dim_forecast_method, dim_production_line, dim_customer_priority
Fact Tables (fact_): fact_demand_fulfillment, fact_inventory_snapshot, fact_inventory_snapshot_ytd
Control Tables (ctl_): ctl_etl_run, ctl_etl_step_log, ctl_dq_check_result
KPIs Tracked
#	KPI	Target	Formula
1	WMAPE (Forecast Accuracy)	< 25%	SUM(|Actual - Forecast|) / SUM(Actual)
2	Forecast Bias	-5% to +5%	SUM(Actual - Forecast) / SUM(Actual)
3	Fill Rate	> 95%	Fulfilled Qty / Actual Demand Qty
4	Stockout Rate	< 3%	Stockout Events / Total Records
5	Days of Inventory	30-60 days	Closing Inventory / Avg Daily Demand
6	SLOB Value	< 5% of inventory	Slow-moving & Obsolete Inventory Value
7	Revenue at Risk	Minimize	Lost revenue due to stockouts
Repository Structure
├── sql/
│   ├── insight_architects_load_dataset_V2.0.sql   # Schema: tables, views, seed data
│   ├── insight_architects_etl_procedures_V2.0.sql  # ETL stored procedures & control tables
│   └── run_etl_v2.sql                              # Data load & ETL execution script
├── data/
│   └── demand_supply_planning.csv                  # Source dataset (1,000 records)
└── README.md
How to Run
Create the database — Open MySQL Workbench, run sql/insight_architects_load_dataset_V2.0.sql
Create ETL procedures — Run sql/insight_architects_etl_procedures_V2.0.sql
Copy CSV — Place data/demand_supply_planning.csv into your MySQL secure_file_priv directory
Load data & run ETL — Update the file path in sql/run_etl_v2.sql to match your secure_file_priv path, then run it
Connect Power BI — Open Power BI Desktop → Get Data → MySQL → localhost:<port> → db_demand_supply
ETL Pipeline
CSV File → LOAD DATA INFILE → psa_demand_supply_raw (PSA)
    → sp_load_dwh → dwh_demand_supply (typed/cleaned)
    → sp_load_dimensions → dim_* tables
    → sp_load_facts → fact_* tables
    → sp_dq_checks → ctl_dq_check_result
    → sp_reconcile → row count validation
Team

Insight Architects — Group 2

License

This project is part of the HFU BCM Data Warehousing & BI course.

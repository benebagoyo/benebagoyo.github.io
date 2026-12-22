-- 05. Guarda solo tablas agregadas para Tableau; ningún dato de clientes individuales
COPY kpi_monthly TO 'exports/kpi_monthly.csv' (HEADER); -- KPIs por mes
COPY kpi_segment TO 'exports/kpi_segment.csv' (HEADER); -- KPIs por mes y segmento
SELECT month, customers_close, ROUND(mrr) AS mrr, ROUND(arpu, 1) AS arpu, ROUND(100 * churn_rate, 1) AS churn_pct FROM kpi_monthly; -- resumen en pantalla

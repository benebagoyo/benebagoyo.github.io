-- 04. Comprueba los datos y los KPIs antes de exportar
SELECT -- columnas del resultado
    COUNT(*) AS filas, -- operaciones distintas
    COUNT(DISTINCT customer_id) AS clientes, -- clientes distintos
    MIN(paid_date) AS primera_fecha, -- inicio de los datos
    MAX(paid_date) AS ultima_fecha, -- final de los datos
    COUNT(*) FILTER (WHERE is_cancel = 1) AS cancelaciones, -- filas de cancelación
    COUNT(*) FILTER (WHERE is_cancel = 0 AND amount_paid = 0) AS sin_pago, -- pruebas gratuitas excluidas
    COUNT(*) FILTER (WHERE amount_paid > 0 AND plan_days = 0) AS duracion_cero, -- planes con duración corregida
    COUNT(*) FILTER (WHERE expire_date < paid_date) AS vence_antes -- vencimientos anteriores a la operación
FROM raw_transactions; -- datos cargados

SELECT CASE WHEN MAX(paid_date) >= (SELECT last_close + grace_days FROM params) THEN 'OK' ELSE error('Faltan datos: el último mes no puede medir las bajas') END AS ventana_de_30_dias -- detiene el proceso si falta el archivo v2
FROM raw_transactions; -- datos cargados

SELECT CASE WHEN COUNT(*) = 0 THEN 'OK' ELSE error('Los clientes no cuadran en algún mes') END AS clientes_cuadran -- apertura + altas + recuperados - bajas = cierre
FROM kpi_monthly -- KPIs del mes
WHERE customers_open + new_customers + returning_customers - churned_customers <> customers_close; -- meses que no cuadran

SELECT CASE WHEN COUNT(*) = 0 THEN 'OK' ELSE error('Los segmentos no suman el total') END AS segmentos_cuadran -- segmentos = total
FROM kpi_monthly AS k -- total mensual
JOIN (SELECT month, SUM(customers_open) AS n, SUM(churned_from_open) AS c, SUM(mrr_open) AS r FROM kpi_segment GROUP BY month) AS s USING (month) -- suma de segmentos
WHERE k.customers_open <> s.n OR k.churned_from_open <> s.c OR ABS(k.mrr_open - s.r) > 0.01 * s.n; -- meses con diferencias

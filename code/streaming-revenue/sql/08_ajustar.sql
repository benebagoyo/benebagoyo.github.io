-- 08. Añade una serie ajustada: trata como activas las suscripciones con cobros interrumpidos
CREATE OR REPLACE TABLE interrupted AS -- clientes que dejaron de tener cobros y volvieron en bloque
SELECT -- columnas de la tabla
    r.customer_id, -- cliente
    r.churn_date, -- fecha de la baja aparente
    r.return_date, -- fecha de vuelta
    p.amount_paid / p.plan_days * 30 AS mrr -- MRR del último pago antes de la interrupción
FROM ( -- cada baja con su vuelta
    SELECT -- columnas de la tabla
        customer_id, -- cliente
        churn_date, -- fecha de baja
        LEAD(start_date) OVER (PARTITION BY customer_id ORDER BY subscription_no) AS return_date -- inicio del periodo siguiente
    FROM subscriptions -- periodos de suscripción
) AS r -- fin de las bajas
JOIN payments AS p ON p.customer_id = r.customer_id AND p.next_paid_date = r.return_date AND p.paid_date < r.churn_date -- último pago previo
WHERE r.return_date IN (DATE '2016-07-31', DATE '2017-01-05'); -- las dos vueltas en bloque

CREATE OR REPLACE TABLE kpi_adjusted AS -- una fila por mes, con las dos versiones
SELECT -- columnas de la tabla
    k.month, -- mes
    k.churn_rate, -- abandono original
    (k.churned_from_open - COALESCE(i.churned, 0)) / (k.customers_open + COALESCE(i.missing_open, 0)) AS churn_rate_adj, -- abandono ajustado
    k.customers_close, -- clientes originales
    k.customers_close + COALESCE(i.missing_close, 0) AS customers_close_adj, -- clientes ajustados
    k.mrr, -- MRR original
    k.mrr + COALESCE(i.missing_mrr, 0) AS mrr_adj -- MRR ajustado
FROM kpi_monthly AS k -- KPIs originales
LEFT JOIN ( -- interrupciones de cada mes
    SELECT -- columnas de la tabla
        m.month, -- mes
        COUNT(*) FILTER (WHERE t.churn_date > m.open_date AND t.churn_date <= m.close_date AND s.customer_id IS NOT NULL) AS churned, -- bajas aparentes entre los clientes de la apertura
        COUNT(*) FILTER (WHERE t.churn_date <= m.open_date AND t.return_date > m.open_date) AS missing_open, -- ausentes en la apertura
        COUNT(*) FILTER (WHERE t.churn_date <= m.close_date AND t.return_date > m.close_date) AS missing_close, -- ausentes en el cierre
        SUM(t.mrr) FILTER (WHERE t.churn_date <= m.close_date AND t.return_date > m.close_date) AS missing_mrr -- MRR ausente en el cierre
    FROM months AS m CROSS JOIN interrupted AS t -- compara cada mes con cada interrupción
    LEFT JOIN snapshot AS s ON s.snapshot_date = m.open_date AND s.customer_id = t.customer_id AND s.churn_date = t.churn_date -- comprueba si estaba activo en la apertura
    GROUP BY m.month -- una fila por mes
) AS i USING (month) -- une por mes
ORDER BY k.month; -- orden cronológico

SELECT CASE WHEN COUNT(*) = COUNT(DISTINCT (customer_id, churn_date)) THEN 'OK' ELSE error('Hay interrupciones duplicadas') END AS sin_duplicados -- cada interrupción cuenta una vez
FROM interrupted; -- interrupciones
COPY kpi_adjusted TO 'exports/kpi_adjusted.csv' (HEADER); -- tabla para el gráfico de líneas de Tableau
SELECT month, ROUND(100 * churn_rate, 1) AS churn_pct, ROUND(100 * churn_rate_adj, 1) AS churn_adj_pct, customers_close, customers_close_adj, ROUND(mrr / 1e6, 1) AS mrr_mill, ROUND(mrr_adj / 1e6, 1) AS mrr_adj_mill FROM kpi_adjusted; -- resumen en pantalla

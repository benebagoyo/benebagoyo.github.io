-- 03. Calcula los KPIs mensuales
CREATE OR REPLACE TABLE months AS -- calendario de meses analizados
SELECT -- columnas del resultado
    CAST(date_trunc('month', close_date) AS DATE) AS month, -- primer día del mes, para Tableau
    CAST(date_trunc('month', close_date) AS DATE) - 1 AS open_date, -- cierre del mes anterior
    close_date -- último día del mes
FROM ( -- subconsulta con las fechas
    SELECT last_day(CAST(m AS DATE)) AS close_date -- pasa cada mes a su último día
    FROM params, generate_series(first_close + 1, last_close, INTERVAL 1 MONTH) AS s(m) -- genera un mes por fila
); -- fin del calendario

CREATE OR REPLACE TABLE snapshot AS -- foto de los clientes activos en cada apertura y cierre
WITH dates AS ( -- fechas de foto sin repetir
    SELECT open_date AS snapshot_date FROM months -- aperturas
    UNION -- une y elimina repetidas
    SELECT close_date FROM months -- cierres
) -- fin del paso previo
SELECT -- columnas del resultado
    d.snapshot_date, -- fecha de la foto
    s.customer_id, -- cliente activo
    s.churn_date, -- fecha en que terminará su periodo
    p.amount_paid / p.plan_days * 30 AS mrr, -- pago normalizado a 30 días
    CASE WHEN p.auto_renew = 1 THEN 'Automática' ELSE 'Manual' END AS renewal_type, -- tipo de renovación
    CASE WHEN p.plan_days <= 31 THEN 'Mensual' WHEN p.plan_days <= 100 THEN 'Trimestral' ELSE 'Largo' END AS plan_type -- duración del plan
FROM dates AS d -- fechas de foto
JOIN subscriptions AS s ON s.start_date <= d.snapshot_date AND s.churn_date > d.snapshot_date -- periodos activos ese día
JOIN payments AS p ON p.customer_id = s.customer_id -- pagos del mismo cliente
    AND p.paid_date <= d.snapshot_date -- hechos hasta ese día
    AND (p.next_paid_date IS NULL OR p.next_paid_date > d.snapshot_date); -- y sin otro posterior: es el último vigente

CREATE OR REPLACE TABLE kpi_monthly AS -- una fila por mes
WITH flows AS ( -- altas y bajas del mes
    SELECT -- columnas del resultado
        m.month, -- mes
        COUNT(*) FILTER (WHERE s.start_date > m.open_date AND s.start_date <= m.close_date AND s.subscription_no = 1) AS new_customers, -- primera suscripción observada
        COUNT(*) FILTER (WHERE s.start_date > m.open_date AND s.start_date <= m.close_date AND s.subscription_no > 1) AS returning_customers, -- clientes recuperados
        COUNT(*) FILTER (WHERE s.churn_date > m.open_date AND s.churn_date <= m.close_date) AS churned_customers -- todas las bajas del mes
    FROM months AS m CROSS JOIN subscriptions AS s -- compara cada mes con cada periodo
    GROUP BY m.month -- una fila por mes
), opening AS ( -- clientes con los que empieza el mes
    SELECT -- columnas del resultado
        m.month, -- mes
        COUNT(*) AS customers_open, -- clientes activos en la apertura
        COUNT(*) FILTER (WHERE s.churn_date <= m.close_date) AS churned_from_open, -- de ellos, los que se dan de baja
        SUM(s.mrr) AS mrr_open, -- MRR de la apertura
        SUM(s.mrr) FILTER (WHERE s.churn_date <= m.close_date) AS mrr_lost -- MRR perdido por esas bajas
    FROM months AS m JOIN snapshot AS s ON s.snapshot_date = m.open_date -- foto de apertura
    GROUP BY m.month -- una fila por mes
), closing AS ( -- clientes con los que termina el mes
    SELECT -- columnas del resultado
        m.month, -- mes
        COUNT(*) AS customers_close, -- clientes activos en el cierre
        SUM(s.mrr) AS mrr -- MRR del cierre
    FROM months AS m JOIN snapshot AS s ON s.snapshot_date = m.close_date -- foto de cierre
    GROUP BY m.month -- una fila por mes
), cash AS ( -- dinero cobrado
    SELECT -- columnas del resultado
        CAST(date_trunc('month', paid_date) AS DATE) AS month, -- mes del pago
        SUM(amount_paid) AS cash_collected -- cobros del mes
    FROM payments -- pagos limpios
    GROUP BY 1 -- una fila por mes
) -- fin del paso previo
SELECT -- columnas del resultado
    *, -- columnas de los cuatro bloques
    churned_from_open / customers_open AS churn_rate, -- tasa de abandono de clientes
    mrr_lost / mrr_open AS mrr_churn_rate, -- tasa de abandono de ingresos
    mrr / customers_close AS arpu -- ingreso medio mensual por cliente
FROM opening JOIN closing USING (month) JOIN flows USING (month) JOIN cash USING (month) -- une los bloques por mes
ORDER BY month; -- orden cronológico

CREATE OR REPLACE TABLE kpi_segment AS -- una fila por mes y segmento de apertura
SELECT -- columnas del resultado
    m.month, -- mes
    s.renewal_type, -- tipo de renovación
    s.plan_type, -- duración del plan
    COUNT(*) AS customers_open, -- clientes en la apertura
    COUNT(*) FILTER (WHERE s.churn_date <= m.close_date) AS churned_from_open, -- bajas del mes
    SUM(s.mrr) AS mrr_open, -- MRR de la apertura
    COALESCE(SUM(s.mrr) FILTER (WHERE s.churn_date <= m.close_date), 0) AS mrr_lost -- MRR perdido
FROM months AS m JOIN snapshot AS s ON s.snapshot_date = m.open_date -- foto de apertura
GROUP BY ALL -- agrupa por mes y segmento
ORDER BY ALL; -- orden estable para exportar

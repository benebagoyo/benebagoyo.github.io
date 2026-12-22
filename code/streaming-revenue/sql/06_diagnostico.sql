-- 06. Investiga meses anómalos: qué planes, precios y días explican las altas y las bajas
CREATE OR REPLACE TEMP TABLE movements AS -- una fila por alta o baja
WITH linked AS ( -- une cada periodo con sus pagos
    SELECT -- columnas del periodo y del pago
        s.customer_id, -- cliente
        s.subscription_no, -- número de periodo
        s.start_date, -- fecha de alta
        s.churn_date, -- fecha de baja
        p.plan_days, -- duración del plan
        p.amount_paid, -- importe pagado
        p.auto_renew, -- tipo de renovación
        ROW_NUMBER() OVER (PARTITION BY s.customer_id, s.subscription_no ORDER BY p.payment_no) AS from_first, -- 1 = primer pago
        ROW_NUMBER() OVER (PARTITION BY s.customer_id, s.subscription_no ORDER BY p.payment_no DESC) AS from_last -- 1 = último pago
    FROM subscriptions AS s -- periodos de suscripción
    JOIN payments AS p ON p.customer_id = s.customer_id AND p.paid_date >= s.start_date AND p.paid_date < s.churn_date -- pagos dentro del periodo
), both_types AS ( -- junta altas y bajas
    SELECT CASE WHEN subscription_no = 1 THEN 'Alta' ELSE 'Recuperado' END AS movement, start_date AS movement_date, plan_days, amount_paid, auto_renew FROM linked WHERE from_first = 1 -- altas, con su primer pago
    UNION ALL -- conserva todas las filas
    SELECT 'Baja', churn_date, plan_days, amount_paid, auto_renew FROM linked WHERE from_last = 1 -- bajas, con su último pago
) -- fin de los pasos previos
SELECT both_types.* -- columnas del movimiento
FROM both_types, params -- añade los límites del análisis
WHERE movement_date > first_close AND movement_date <= last_close; -- solo meses analizados

SELECT CASE WHEN COUNT(*) = 0 THEN 'OK' ELSE error('El diagnóstico no coincide con los KPIs') END AS diagnostico_cuadra -- compara con la tabla de KPIs
FROM kpi_monthly AS k -- KPIs por mes
JOIN (SELECT CAST(date_trunc('month', movement_date) AS DATE) AS month, COUNT(*) FILTER (WHERE movement = 'Baja') AS bajas, COUNT(*) FILTER (WHERE movement <> 'Baja') AS altas FROM movements GROUP BY 1) AS m USING (month) -- movimientos por mes
WHERE k.churned_customers <> m.bajas OR k.new_customers + k.returning_customers <> m.altas; -- meses con diferencias

COPY (SELECT CAST(date_trunc('month', movement_date) AS DATE) AS month, movement, plan_days, amount_paid, auto_renew, COUNT(*) AS customers FROM movements GROUP BY ALL ORDER BY month, movement, customers DESC) TO 'exports/diag_planes.csv' (HEADER); -- detalle por plan y precio
COPY (SELECT movement_date, movement, COUNT(*) AS customers FROM movements GROUP BY ALL ORDER BY ALL) TO 'exports/diag_dias.csv' (HEADER); -- detalle por día

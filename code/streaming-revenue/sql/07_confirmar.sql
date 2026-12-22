-- 07. Comprueba si las bajas masivas son clientes que volvieron a la vez
SET preserve_insertion_order = false; -- reduce la memoria necesaria
SET memory_limit = '5GB'; -- si necesita más, usa el disco
CREATE OR REPLACE TEMP TABLE returns AS -- una fila por baja, con la vuelta si la hubo
SELECT -- columnas de la tabla
    customer_id, -- cliente
    churn_date, -- fecha de baja
    LEAD(start_date) OVER (PARTITION BY customer_id ORDER BY subscription_no) AS return_date -- inicio del periodo siguiente
FROM subscriptions; -- periodos de suscripción

COPY ( -- 1: qué fue de las bajas de cada mes
    SELECT -- columnas del resultado
        CAST(date_trunc('month', churn_date) AS DATE) AS churn_month, -- mes de la baja
        COUNT(*) AS churned, -- bajas del mes
        COUNT(return_date) AS came_back, -- bajas que volvieron en algún momento
        COUNT(*) FILTER (WHERE return_date = DATE '2016-07-31') AS back_31_jul, -- volvieron el 31 de julio de 2016
        COUNT(*) FILTER (WHERE return_date = DATE '2017-01-05') AS back_5_jan, -- volvieron el 5 de enero de 2017
        COUNT(*) FILTER (WHERE return_date - churn_date <= 35) AS back_within_35_days -- volvieron justo después del periodo de gracia
    FROM returns, params -- añade los límites del análisis
    WHERE churn_date > first_close AND churn_date <= last_close -- solo meses analizados
    GROUP BY 1 ORDER BY 1 -- una fila por mes
) TO 'exports/conf_vueltas.csv' (HEADER); -- guarda el resultado

CREATE OR REPLACE TEMP TABLE groups AS -- clientes de las dos vueltas masivas
SELECT -- columnas de la tabla
    customer_id, -- cliente
    churn_date, -- fecha de baja
    return_date, -- fecha de vuelta
    CASE WHEN return_date = DATE '2016-07-31' THEN 'Vuelta 31-jul-2016' ELSE 'Vuelta 5-ene-2017' END AS grupo -- nombre del grupo
FROM returns -- bajas con su vuelta
WHERE return_date IN (DATE '2016-07-31', DATE '2017-01-05'); -- solo esas dos fechas

COPY ( -- 2: qué operaciones originales tienen antes, durante y después de la ausencia
    WITH original AS ( -- vuelve a leer los archivos para recuperar el método de pago
        SELECT DISTINCT -- elimina filas repetidas
            hash(msno) AS customer_id, -- mismo identificador que en 01_cargar.sql
            payment_method_id, -- método de pago codificado
            CAST(is_cancel AS INTEGER) AS is_cancel, -- 1 = cancelación
            CAST(actual_amount_paid AS DOUBLE) AS amount_paid, -- importe pagado
            CAST(strptime(CAST(transaction_date AS VARCHAR), '%Y%m%d') AS DATE) AS paid_date -- fecha de la operación
        FROM read_csv(['data/transactions.csv', 'data/transactions_v2.csv'], header = true, union_by_name = true) -- archivos de Kaggle
    ) -- fin de la lectura
    SELECT -- columnas del resultado
        g.grupo, -- grupo de vuelta masiva
        CASE WHEN o.paid_date < g.churn_date THEN '1 Antes' WHEN o.paid_date < g.return_date THEN '2 Durante' ELSE '3 Después' END AS phase, -- momento de la operación
        o.payment_method_id, -- método de pago
        o.is_cancel, -- 1 = cancelación
        o.amount_paid = 0 AS free, -- verdadero si el importe es cero
        COUNT(*) AS operations, -- operaciones
        COUNT(DISTINCT o.customer_id) AS customers -- clientes distintos
    FROM groups AS g JOIN original AS o USING (customer_id) -- operaciones de esos clientes
    GROUP BY ALL HAVING COUNT(DISTINCT o.customer_id) >= 10 ORDER BY ALL -- omite grupos muy pequeños
) TO 'exports/conf_operaciones.csv' (HEADER); -- guarda el resultado
SELECT 'OK' AS confirmacion_terminada; -- aviso final

-- 02. Convierte pagos sueltos en periodos de suscripción
CREATE OR REPLACE TABLE params AS -- límites del análisis en un solo sitio
SELECT -- columnas del resultado
    30 AS grace_days, -- días sin pagar tras el vencimiento para contar una baja
    DATE '2015-12-31' AS first_close, -- cierre previo al primer mes analizado
    DATE '2017-02-28' AS last_close; -- último cierre con 30 días posteriores observables

CREATE OR REPLACE TABLE payments AS -- una fila por cliente y día de pago
WITH events AS ( -- ordena la historia de cada cliente
    SELECT -- columnas del resultado
        *, -- conserva todas las columnas
        SUM(CASE WHEN is_cancel = 0 AND amount_paid > 0 THEN 1 ELSE 0 END) OVER w AS payment_no -- numera los pagos; una cancelación hereda el número del pago anterior
    FROM raw_transactions -- pagos sin filtrar
    WHERE is_cancel = 1 OR amount_paid > 0 -- descarta pruebas gratuitas
    WINDOW w AS (PARTITION BY customer_id ORDER BY paid_date, is_cancel, expire_date, amount_paid, plan_days, auto_renew, list_price ROWS UNBOUNDED PRECEDING) -- orden cronológico por cliente, con desempates fijos
), grouped AS ( -- resume cada pago junto con su posible cancelación
    SELECT -- columnas del resultado
        customer_id, -- cliente
        payment_no, -- número de pago
        MIN(paid_date) FILTER (WHERE is_cancel = 0) AS paid_date, -- fecha del pago
        ANY_VALUE(amount_paid) FILTER (WHERE is_cancel = 0) AS amount_paid, -- importe pagado
        ANY_VALUE(auto_renew) FILTER (WHERE is_cancel = 0) AS auto_renew, -- tipo de renovación
        ANY_VALUE(plan_days) FILTER (WHERE is_cancel = 0) AS plan_days, -- duración declarada
        ANY_VALUE(expire_date) FILTER (WHERE is_cancel = 0) AS planned_end, -- vencimiento previsto
        ARG_MAX(expire_date, (paid_date, expire_date)) FILTER (WHERE is_cancel = 1) AS cancelled_end -- vencimiento tras la última cancelación
    FROM events -- historia ordenada
    WHERE payment_no > 0 -- ignora cancelaciones sin pago previo observado
    GROUP BY customer_id, payment_no -- una fila por pago
) -- fin del paso previo
SELECT -- columnas del resultado
    customer_id, -- cliente
    payment_no, -- número de pago
    paid_date, -- fecha del pago
    LEAD(paid_date) OVER (PARTITION BY customer_id ORDER BY payment_no) AS next_paid_date, -- fecha del pago siguiente
    amount_paid, -- importe pagado
    auto_renew, -- tipo de renovación
    CASE WHEN plan_days > 0 THEN plan_days WHEN planned_end > paid_date THEN planned_end - paid_date ELSE 30 END AS plan_days, -- corrige planes con duración 0
    GREATEST(paid_date, COALESCE(cancelled_end, planned_end)) AS end_date -- fin real; nunca anterior al pago
FROM grouped; -- pagos resumidos

CREATE OR REPLACE TABLE subscriptions AS -- periodos continuos de suscripción (técnica «gaps and islands»)
WITH gaps AS ( -- compara cada pago con el anterior
    SELECT -- columnas del resultado
        *, -- conserva todas las columnas
        LAG(end_date) OVER (PARTITION BY customer_id ORDER BY payment_no) AS previous_end -- fin del pago anterior
    FROM payments -- pagos limpios
), islands AS ( -- marca dónde empieza cada periodo
    SELECT -- columnas del resultado
        gaps.*, -- conserva todas las columnas
        SUM(CASE WHEN previous_end IS NULL OR paid_date > previous_end + grace_days THEN 1 ELSE 0 END) OVER (PARTITION BY customer_id ORDER BY payment_no) AS subscription_no -- suma 1 cuando hay una interrupción de más de 30 días
    FROM gaps, params -- añade el periodo de gracia
) -- fin del paso previo
SELECT -- columnas del resultado
    customer_id, -- cliente
    subscription_no, -- número de periodo; 2 o más = cliente recuperado
    MIN(paid_date) AS start_date, -- inicio del periodo
    ARG_MAX(end_date, payment_no) + 1 AS churn_date -- primer día sin suscripción
FROM islands -- pagos con su periodo
GROUP BY customer_id, subscription_no; -- una fila por periodo

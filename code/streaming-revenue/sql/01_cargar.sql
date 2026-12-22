-- 01. Carga los pagos originales y les da un formato utilizable
CREATE OR REPLACE TABLE raw_transactions AS -- tabla con los pagos sin filtrar
SELECT DISTINCT -- elimina filas idénticas repetidas entre los dos archivos
    hash(msno) AS customer_id, -- identificador del cliente convertido en número, para ahorrar memoria
    CAST(payment_plan_days AS INTEGER) AS plan_days, -- duración del plan en días
    CAST(plan_list_price AS DOUBLE) AS list_price, -- precio de tarifa en dólares taiwaneses (NTD)
    CAST(actual_amount_paid AS DOUBLE) AS amount_paid, -- importe realmente pagado en NTD
    CAST(is_auto_renew AS INTEGER) AS auto_renew, -- 1 = renovación automática
    CAST(is_cancel AS INTEGER) AS is_cancel, -- 1 = la fila es una cancelación
    CAST(strptime(CAST(transaction_date AS VARCHAR), '%Y%m%d') AS DATE) AS paid_date, -- fecha de la operación
    CAST(strptime(CAST(membership_expire_date AS VARCHAR), '%Y%m%d') AS DATE) AS expire_date -- fecha en que vence la suscripción
FROM read_csv(['data/transactions.csv', 'data/transactions_v2.csv'], header = true, union_by_name = true); -- lee los dos archivos de Kaggle

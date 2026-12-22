# Diccionario de KPIs

Periodo: enero de 2016 a febrero de 2017. Importes en dólares taiwaneses (NTD).

| KPI | Definición | Columna |
|---|---|---|
| Cliente activo | Cliente de pago cuya suscripción no ha terminado ese día; sigue activo si renueva dentro de los 30 días posteriores al vencimiento | `customers_open`, `customers_close` |
| Baja | Cliente que no vuelve a pagar en los 30 días posteriores al vencimiento; se fecha el día siguiente al vencimiento | `churned_customers` |
| Tasa de abandono | Bajas entre los clientes activos al empezar el mes ÷ clientes activos al empezar el mes | `churn_rate` |
| MRR | Último pago de cada cliente activo ÷ días del plan × 30, sumado al cierre del mes | `mrr` |
| Tasa de abandono de ingresos | MRR de los clientes que se dan de baja ÷ MRR al empezar el mes | `mrr_churn_rate` |
| ARPU | MRR ÷ clientes activos al cierre | `arpu` |
| Cobros | Importe cobrado en el mes, sin repartir entre los meses del plan | `cash_collected` |
| Alta | Primera suscripción de pago observada en los datos | `new_customers` |
| Recuperado | Cliente que vuelve tras una baja | `returning_customers` |

## Decisiones que cambian las cifras

- **Pruebas gratuitas:** se excluyen. Incluirlas subiría la tasa de abandono.
- **Periodo de gracia:** 30 días, el mismo criterio que usa KKBox.
- **Cancelaciones:** adelantan la fecha de fin, pero no cuentan como cobro.
- **Año 2015:** no se analiza, porque no se ven los pagos anteriores a los datos y muchos clientes antiguos parecerían nuevos.
- **Planes con duración 0:** se usa el tiempo entre el pago y el vencimiento.
- **MRR y cobros no coinciden:** un plan anual se cobra una vez, pero su MRR se reparte en periodos de 30 días.

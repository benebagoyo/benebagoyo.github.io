# Ingresos y abandono en una plataforma de música (KKBox)

Análisis en SQL (DuckDB) de 23 millones de pagos reales de KKBox, un servicio de streaming de música, con un [dashboard en Tableau Public](https://public.tableau.com/app/profile/benedict.bagoyo/viz/KKBoxingresosyabandonodesuscripciones/Dashboard1).

*SQL analysis of 23 million real payments from a music streaming service, with a Tableau dashboard. Code in Spanish; [case study in English](https://benebagoyo.github.io/projects/streaming-revenue.html).*

## Resultados (enero 2016 - febrero 2017)

| | Valor |
|---|---|
| Clientes activos | 950.546 → 1.177.140 (+23,8 %) |
| MRR | NT$ 127,7 M → 152,4 M (+19,3 %) |
| Ingreso medio por cliente | NT$ 134,4 → 129,5 (−3,6 %) |
| Abandono mensual habitual | entre el 3 % y el 6 % |

| Segmento | % de clientes | Abandono mensual | % del MRR perdido |
|---|---|---|---|
| Automática · mensual | 73,6 % | 3,4 % | 50,8 % |
| **Manual · mensual** | **10,1 %** | **17,2 %** | **39,6 %** |
| Manual · largo | 15,5 % | 2,8 % | 8,2 % |
| Manual · trimestral | 0,8 % | 8,2 % | 1,3 % |

**El pico de marzo de 2016 no es abandono real.** El abandono subió al 13,3 %, pero 70.663 de esas 131.991 bajas volvieron todas el mismo día, el 31 de julio, con el mismo método de pago. Lo trato como una interrupción de cobros: sin esos clientes, el abandono de marzo ronda el 6 %. Las dos series se publican juntas.

## Cómo reproducirlo

1. Descarga `transactions.csv` y `transactions_v2.csv` de la [competición de KKBox en Kaggle](https://www.kaggle.com/c/kkbox-churn-prediction-challenge/data) y guárdalos descomprimidos en `data/`. No se incluyen aquí: están sujetos a las reglas de la competición.
2. Instala DuckDB.
3. Desde esta carpeta, ejecuta `duckdb kkbox.duckdb < ejecutar.sql`. Tarda alrededor de un minuto y necesita unos 4 GB de memoria.

El proceso se detiene si los datos no cuadran. Los resultados quedan en `exports/` y son solo datos agregados.

## Contenido

| Archivo | Qué hace |
|---|---|
| `sql/01_cargar.sql` | Une los dos archivos y convierte fechas y tipos |
| `sql/02_modelo.sql` | Agrupa los pagos en periodos de suscripción continuos |
| `sql/03_kpis.sql` | Calcula MRR, abandono e ingreso medio por mes y segmento |
| `sql/04_comprobar.sql` | Comprueba que las cifras cuadran |
| `sql/05_exportar.sql` | Guarda las tablas para Tableau |
| `sql/06_diagnostico.sql` | Desglosa altas y bajas por plan, precio y día |
| `sql/07_confirmar.sql` | Comprueba si las bajas masivas volvieron a la vez |
| `sql/08_ajustar.sql` | Añade la serie ajustada junto a la original |
| `diccionario_kpis.md` | Define cada KPI y las decisiones que cambian las cifras |

`06` y `07` son consultas de investigación y se ejecutan aparte; `ejecutar.sql` incluye `08`.

## Límites

- Que el pago automático vaya con menos abandono no demuestra que lo cause: quien ya piensa quedarse puede ser quien lo elige.
- Los datos no explican por qué se interrumpieron los cobros; solo muestran que esos clientes volvieron juntos.
- Los meses anteriores a 2016 no se analizan, porque no se ven los pagos previos a los datos.

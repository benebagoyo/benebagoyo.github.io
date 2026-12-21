# ¿A quién llamar? Campaña de depósitos de un banco

Regresión logística en R que ordena a los clientes según su probabilidad de contratar un depósito a plazo y recomienda a cuántos llamar.

*A logistic regression in R that ranks bank customers by how likely they are to open a term deposit. Code in Spanish; [case study in English](https://benebagoyo.github.io/projects/bank-marketing.html).*

| Resultado en prueba (13.562 clientes) | Valor |
|---|---|
| AUC | 0,764 (IC 95 %: 0,750–0,777) |
| Contrataciones captadas llamando al 30 % mejor puntuado | 65 % |
| Lift en el 10 % superior | 3,9× |

![Curva de ganancias](figures/fig09_ganancias_deciles.png)

## Contenido

- `analysis.R`: análisis completo, de la limpieza a la recomendación.
- `results/`: tablas generadas por el script; `summary.json` reúne las cifras principales.
- `figures/`: gráficos generados por el script.

## Cómo reproducirlo

1. Descarga [Bank Marketing de UCI](https://archive.ics.uci.edu/dataset/222/bank+marketing), abre `bank.zip` y guarda `bank-full.csv` en `data/`.
2. Instala los paquetes: `install.packages(c("tidyverse", "car", "broom", "glmnet", "pROC", "caret", "scales", "jsonlite"))`.
3. Desde esta carpeta, ejecuta `Rscript analysis.R`. Tarda unos minutos y la semilla está fijada en 42.

## Límites

- El coste por llamada (5 €) y el margen por contratación (100 €) son supuestos, no datos del banco.
- Los datos son de 2008–2010, así que los efectos del mes y del canal pueden no mantenerse hoy.

## Datos

Moro, S., Rita, P. y Cortez, P. (2014). *Bank Marketing* [Dataset]. UCI Machine Learning Repository. https://doi.org/10.24432/C5K306

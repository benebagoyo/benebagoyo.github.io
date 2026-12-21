# Scoring de riesgo de crédito (FICO HELOC)

Regresión logística de tres variables que estima la probabilidad de impago y permite explicar cada puntuación.

*A three-variable logistic regression that estimates default risk and explains each score. Notebook in Spanish; [case study in English](https://benebagoyo.github.io/projects/credit-risk.html).*

| Resultado en prueba (2.905 solicitudes) | Valor |
|---|---|
| AUC | 0,797 |
| Sensibilidad / especificidad (umbral 0,5) | 74 % / 71 % |
| Hosmer-Lemeshow | p = 0,013 (calibración imperfecta; mayor diferencia, unos 7 puntos) |

El análisis completo, con gráficos, está en [`heloc_credit_risk.ipynb`](heloc_credit_risk.ipynb).

## Cómo reproducirlo

1. Los datos no se incluyen, porque FICO los distribuye con sus propias condiciones. La versión utilizada es [FICO-HELOC-cleaned en OpenML](https://www.openml.org/d/45553); la fuente original es la [comunidad de FICO](https://community.fico.com/s/explainable-machine-learning-challenge).
2. Guarda el archivo ARFF como `data/heloc.arff`.
3. Instala las dependencias con `pip install -r requirements.txt`.
4. Abre el cuaderno con Jupyter y ejecuta todas las celdas. La semilla está fijada en 42.

## Límites

- El modelo es explicable, pero no se ha evaluado su cumplimiento de Basilea III/IV ni del Reglamento de IA de la UE.
- El 51,5 % de la muestra impaga, así que habría que recalibrarlo antes de aplicarlo a otra cartera.

# =============================================================================
# Regresión logística — Bank Marketing (UCI): ¿quién contrata el depósito a plazo?
# -----------------------------------------------------------------------------
# Ejecutar desde esta carpeta (code/bank-marketing):
#   Rscript analysis.R
# Entrada : data/bank-full.csv (sep = ";", 45.211 filas, objetivo y = yes/no)
# Salidas : results/*.csv, results/summary.json y figures/*.png
# Decisiones principales:
#   - se elimina `duration` (fuga de información: sólo se conoce tras la llamada)
#   - dummies de las categóricas eliminando la primera categoría (drop_first)
#   - partición 70/30 estratificada por y, semilla 42
# =============================================================================

invisible(Sys.setlocale("LC_ALL", "en_US.UTF-8"))
suppressPackageStartupMessages({
  library(tidyverse)
  library(car)
  library(broom)
  library(glmnet)
  library(pROC)
  library(caret)
  library(scales)
  library(jsonlite)
})

set.seed(42)
options(dplyr.summarise.inform = FALSE, width = 150)

OUT <- "."   # carpeta del proyecto (directorio de trabajo)
RES <- file.path(OUT, "results"); FIG <- file.path(OUT, "figures")
dir.create(RES, showWarnings = FALSE, recursive = TRUE)
dir.create(FIG, showWarnings = FALSE, recursive = TRUE)

notes <- character(0)
add_note <- function(...) notes <<- c(notes, paste0(...))
wcsv <- function(df, name) write_csv(df, file.path(RES, name), na = "")
gsave <- function(p, name, w = 8, h = 5) ggsave(file.path(FIG, name), p, width = w, height = h, dpi = 150, bg = "white")
theme_set(theme_minimal(base_size = 11) +
            theme(plot.title = element_text(face = "bold"), legend.position = "bottom", panel.grid.minor = element_blank()))
pct <- label_percent(accuracy = 0.1, decimal.mark = ",")
fmt_p <- function(p) ifelse(is.na(p), "NA", ifelse(p < 0.001, "p<0.001", sprintf("p=%.3f", p)))   # formato de p-valores en textos
skew <- function(x) { x <- x[is.finite(x)]; mean((x - mean(x))^3) / sd(x)^3 }

# -----------------------------------------------------------------------------
# 1. Carga y limpieza básica
# -----------------------------------------------------------------------------
raw <- read.csv("data/bank-full.csv", sep = ";", stringsAsFactors = FALSE)   # datos originales de UCI
stopifnot(nrow(raw) == 45211)
datos <- raw |> select(-duration) |>
  mutate(y01 = as.integer(y == "yes"))
cat_cols <- c("job", "marital", "education", "default", "housing", "loan", "contact", "month", "poutcome")
num_cols <- c("age", "balance", "day", "campaign", "pdays", "previous")
# Niveles en orden alfabético => la "primera" categoría eliminada coincide con pandas.get_dummies(drop_first=True)
for (v in cat_cols) datos[[v]] <- factor(datos[[v]], levels = sort(unique(datos[[v]])))
add_note("Se elimina `duration` (duración de la llamada): sólo se conoce después de la llamada y predice casi perfectamente y=0 cuando vale 0 — fuga de información (leakage).")
add_note(sprintf("Sin NA explícitos, pero hay categorías 'unknown': job=%d, education=%d, contact=%d, poutcome=%d. Se tratan como una categoría más (no se imputan).",
                 sum(datos$job == "unknown"), sum(datos$education == "unknown"), sum(datos$contact == "unknown"), sum(datos$poutcome == "unknown")))

# -----------------------------------------------------------------------------
# 2. Partición estratificada 70/30 (semilla 42)
# -----------------------------------------------------------------------------
set.seed(42)
idx_train <- createDataPartition(datos$y, p = 0.7, list = FALSE)[, 1]
datos$particion <- ifelse(seq_len(nrow(datos)) %in% idx_train, "train", "test")
train <- datos[datos$particion == "train", ]; test <- datos[datos$particion == "test", ]
clase <- bind_rows(datos |> mutate(particion = "total"), datos) |>
  group_by(particion) |> summarise(n = n(), n_yes = sum(y01), n_no = sum(1 - y01), tasa_yes = mean(y01))
wcsv(clase, "balance_clases.csv")
add_note(sprintf("Clases desbalanceadas: tasa de suscripción = %.2f%% (%d de %d). Un clasificador trivial 'todos no' tiene accuracy %.1f%%: la accuracy no es buena métrica; usar AUC, sensibilidad/especificidad, lift.",
                 100 * mean(datos$y01), sum(datos$y01), nrow(datos), 100 * (1 - mean(datos$y01))))

# -----------------------------------------------------------------------------
# 3. EDA: asociación univariante con y (sobre la muestra completa)
# -----------------------------------------------------------------------------
cramer_v <- function(tab) { chi <- suppressWarnings(chisq.test(tab, correct = FALSE)); sqrt(unname(chi$statistic) / (sum(tab) * (min(dim(tab)) - 1))) }
eda_cat <- map_dfr(cat_cols, function(v) {
  tab <- table(datos[[v]], datos$y)
  chi <- suppressWarnings(chisq.test(tab, correct = FALSE))
  tibble(variable = v, n_niveles = nrow(tab), chi2 = unname(chi$statistic), gl = unname(chi$parameter), p_valor = chi$p.value,
         cramer_v = cramer_v(tab), min_frec_esperada = min(chi$expected))
}) |> arrange(desc(cramer_v))
wcsv(eda_cat, "eda_categoricas_chi2.csv")
eda_cat_niv <- map_dfr(cat_cols, function(v) datos |> group_by(nivel = as.character(.data[[v]])) |>
                         summarise(n = n(), tasa_yes = mean(y01)) |> mutate(variable = v, .before = 1)) |>
  mutate(pct_muestra = n / nrow(datos))
wcsv(eda_cat_niv, "eda_categoricas_tasa_por_nivel.csv")

eda_num <- map_dfr(num_cols, function(v) {
  x1 <- datos[[v]][datos$y01 == 1]; x0 <- datos[[v]][datos$y01 == 0]
  tt <- t.test(x1, x0, var.equal = FALSE)
  mw <- wilcox.test(x1, x0, exact = FALSE)
  sp <- sqrt((var(x1) + var(x0)) / 2)
  tibble(variable = v, media_yes = mean(x1), media_no = mean(x0), mediana_yes = median(x1), mediana_no = median(x0),
         welch_t = unname(tt$statistic), welch_gl = unname(tt$parameter), welch_p = tt$p.value,
         dif_media_ic95_inf = tt$conf.int[1], dif_media_ic95_sup = tt$conf.int[2],
         cohen_d = (mean(x1) - mean(x0)) / sp,
         mann_whitney_W = unname(mw$statistic), mann_whitney_p = mw$p.value,
         rank_biserial = 2 * unname(mw$statistic) / (length(x1) * length(x0)) - 1,   # = 2·AUC − 1
         asimetria = skew(datos[[v]]))
})
wcsv(eda_num, "eda_numericas_tests.csv")

p <- eda_cat_niv |> ggplot(aes(tasa_yes, reorder(nivel, tasa_yes))) + geom_col(fill = "#1f5f99") +
  geom_vline(xintercept = mean(datos$y01), linetype = 2, colour = "#c0392b") +
  facet_wrap(~variable, scales = "free_y", ncol = 3) + scale_x_continuous(labels = pct) +
  labs(title = "Tasa de suscripción por categoría", subtitle = "Línea: tasa media global", x = "Tasa de 'yes'", y = NULL) +
  theme(axis.text.y = element_text(size = 7))
gsave(p, "fig01_tasa_por_categoria.png", 11, 10)
p <- datos |> select(all_of(num_cols), y) |> pivot_longer(-y) |>
  ggplot(aes(y, value, fill = y)) + geom_boxplot(outlier.alpha = 0.1, outlier.size = 0.5) +
  facet_wrap(~name, scales = "free_y") + scale_fill_manual(values = c(no = "grey70", yes = "#1f5f99"), guide = "none") +
  labs(title = "Variables numéricas según suscripción", x = "¿Suscribe?", y = NULL)
gsave(p, "fig02_numericas_por_clase.png", 9, 6)

# -----------------------------------------------------------------------------
# 4. Ingeniería de variables (justificación en notes y en transformaciones.csv)
# -----------------------------------------------------------------------------
# pdays = -1 <=> previous = 0 <=> poutcome = 'unknown' (salvo 5 casos): "nunca contactado antes".
cruce_pdays <- datos |> count(nunca_contactado = pdays == -1, previous_cero = previous == 0, poutcome)
wcsv(cruce_pdays, "pdays_cruce_poutcome.csv")
add_note(sprintf("pdays = -1 significa 'nunca contactado'; coincide exactamente con previous = 0 y (salvo %d casos) con poutcome = 'unknown'. Usar pdays tal cual mezcla un código centinela con días. Se crea el indicador nunca_contactado y pdays_log = log(1+pdays) sólo para contactados (0 si nunca). Los %d casos poutcome='unknown' con contacto previo se recodifican a 'other'. El indicador nunca_contactado sustituye a la dummy poutcome_unknown (serían idénticas).",
                 sum(datos$poutcome == "unknown" & datos$pdays != -1), sum(datos$poutcome == "unknown" & datos$pdays != -1)))

# Umbrales de winsorización calculados SOLO en train (evita fuga hacia test)
q_bal <- quantile(train$balance, c(0.01, 0.99))
q_camp <- quantile(train$campaign, 0.99)
transformar <- function(d) {
  d |> mutate(
    nunca_contactado = as.integer(pdays == -1),
    pdays_log = ifelse(pdays == -1, 0, log1p(pdays)),
    previous_log = log1p(previous),
    poutcome = factor(ifelse(poutcome == "unknown" & pdays != -1, "other", as.character(poutcome)),
                      levels = c("failure", "other", "success", "unknown")),
    balance_w_k = pmin(pmax(balance, q_bal[1]), q_bal[2]) / 1000,     # miles de €, winsorizado p1–p99
    campaign_log = log(pmin(campaign, q_camp)),                         # campaign >= 1; tope p99
    edad2 = ((age - 40) / 10)^2                                         # curvatura en U de la edad
  )
}
datos_t <- transformar(datos); train_t <- transformar(train); test_t <- transformar(test)
transf <- tibble(
  variable = c("balance", "campaign", "previous", "pdays", "age"),
  transformacion = c(sprintf("winsorización p1–p99 de train [%.0f, %.0f] € y escala en miles (balance_w_k); admite negativos, por eso no log",
                             q_bal[1], q_bal[2]),
                     sprintf("log(campaign) con tope en p99 de train (%.0f llamadas)", q_camp),
                     "log(1+previous)", "indicador nunca_contactado + log(1+pdays) para contactados",
                     "se añade edad2 = ((edad−40)/10)^2 para capturar la forma en U (jóvenes y mayores suscriben más)"),
  asimetria_original = c(skew(datos$balance), skew(datos$campaign), skew(datos$previous), skew(datos$pdays[datos$pdays != -1]), skew(datos$age)),
  asimetria_transformada = c(skew(datos_t$balance_w_k), skew(datos_t$campaign_log), skew(datos_t$previous_log),
                             skew(datos_t$pdays_log[datos_t$nunca_contactado == 0]), NA))
wcsv(transf, "transformaciones.csv")
add_note(sprintf("Asimetría: balance %.1f (máx %s €, mín %s €) → winsorizado %.2f; campaign %.1f → log %.2f; previous %.1f → log1p %.2f. Sin transformar, unos pocos valores extremos dominan la pendiente logit.",
                 transf$asimetria_original[1], format(max(datos$balance), big.mark = ".", decimal.mark = ","), format(min(datos$balance), big.mark = ".", decimal.mark = ","),
                 transf$asimetria_transformada[1], transf$asimetria_original[2], transf$asimetria_transformada[2],
                 transf$asimetria_original[3], transf$asimetria_transformada[3]))

# Matriz de diseño con dummies drop-first, como pandas.get_dummies(drop_first=True)
dummies <- function(d, cols, nums) {
  mm <- model.matrix(as.formula(paste("~", paste(c(nums, cols), collapse = " + "))), data = d)[, -1, drop = FALSE]
  colnames(mm) <- gsub("^(job|marital|education|default|housing|loan|contact|month|poutcome)", "\\1_", colnames(mm))
  colnames(mm) <- make.names(colnames(mm))
  as_tibble(mm)
}
# (a) diseño "crudo" = variables numéricas sin transformar
X_raw_tr <- dummies(train, cat_cols, num_cols); X_raw_te <- dummies(test, cat_cols, num_cols)
# (b) diseño transformado (el que se usa para selección y modelo final)
num_t <- c("age", "edad2", "balance_w_k", "day", "campaign_log", "pdays_log", "previous_log", "nunca_contactado")
X_tr <- dummies(train_t, cat_cols, num_t) |> select(-poutcome_unknown)
X_te <- dummies(test_t, cat_cols, num_t) |> select(-poutcome_unknown)
y_tr <- train$y01; y_te <- test$y01
add_note(sprintf("Categorías de referencia (drop-first alfabético): job=admin., marital=divorced, education=primary, default=no, housing=no, loan=no, contact=cellular, month=apr, poutcome=failure. Diseño transformado: %d predictores.", ncol(X_tr)))

# -----------------------------------------------------------------------------
# 5. Modelo A (sólo educación) vs. modelo completo: chequeo de confusión
# -----------------------------------------------------------------------------
fit_glm <- function(X, y) glm(y ~ ., data = bind_cols(X, y = y), family = binomial)
cols_A <- grep("^education_", names(X_raw_tr), value = TRUE)
mA <- fit_glm(X_raw_tr[, cols_A], y_tr)
mB <- fit_glm(X_raw_tr, y_tr)
trdf_t <- bind_cols(X_tr, y = y_tr)          # data.frame global: step() necesita reevaluar la llamada
mB_t <- glm(y ~ ., data = trdf_t, family = binomial)
conf_tab <- map_dfr(list(`A: sólo educación` = mA, `B: completo (sin transformar)` = mB, `B': completo (transformado)` = mB_t),
                    ~ tidy(.x, conf.int = FALSE) |> filter(grepl("^education_", term)), .id = "modelo") |>
  mutate(odds_ratio = exp(estimate), or_ic95_inf = exp(estimate - 1.959964 * std.error), or_ic95_sup = exp(estimate + 1.959964 * std.error))
wcsv(conf_tab, "confusion_educacion_modeloA_vs_completo.csv")
bA <- coef(mA)["education_tertiary"]; bB <- coef(mB)["education_tertiary"]
conf_res <- list(nota = "modelo_completo = GLM con TODAS las variables sin transformar, sin selección; no es el modelo final",
                 coef_tertiary_modelo_A_solo_educacion = unname(bA), coef_tertiary_modelo_completo_crudo = unname(bB),
                 cambio_relativo = unname((bB - bA) / bA), OR_modelo_A_solo_educacion = unname(exp(bA)), OR_modelo_completo_crudo = unname(exp(bB)),
                 criterio_10pct_confusion = abs((bB - bA) / bA) > 0.10)
add_note(sprintf("Chequeo de confusión con education_tertiary: β_A=%.3f (OR %.2f) → β_completo=%.3f (OR %.2f), cambio %.0f%% (%s al criterio del 10%%).",
                 bA, exp(bA), bB, exp(bB), 100 * (bB - bA) / bA, ifelse(abs((bB - bA) / bA) > 0.1, "hay confusión", "sin confusión relevante")))

# -----------------------------------------------------------------------------
# 6. Selección de variables: LASSO (glmnet, CV 10 pliegues) y stepwise AIC
# -----------------------------------------------------------------------------
set.seed(42)
foldid <- sample(rep(1:10, length.out = nrow(X_tr)))
cvl <- cv.glmnet(as.matrix(X_tr), y_tr, family = "binomial", alpha = 1, foldid = foldid, type.measure = "deviance", standardize = TRUE)
cvl_auc <- cv.glmnet(as.matrix(X_tr), y_tr, family = "binomial", alpha = 1, foldid = foldid, type.measure = "auc", standardize = TRUE)
coef_l <- function(s) { cf <- as.matrix(coef(cvl, s = s)); tibble(variable = rownames(cf), coef = cf[, 1]) }
lasso_tab <- full_join(coef_l("lambda.min") |> rename(coef_lambda_min = coef), coef_l("lambda.1se") |> rename(coef_lambda_1se = coef), by = "variable") |>
  filter(variable != "(Intercept)") |>
  mutate(sel_lambda_min = coef_lambda_min != 0, sel_lambda_1se = coef_lambda_1se != 0)
vars_min <- lasso_tab$variable[lasso_tab$sel_lambda_min]; vars_1se <- lasso_tab$variable[lasso_tab$sel_lambda_1se]
cv_info <- tibble(lambda = c("lambda.min", "lambda.1se"), valor = c(cvl$lambda.min, cvl$lambda.1se),
                  log_lambda = log(c(cvl$lambda.min, cvl$lambda.1se)),
                  cv_deviance = cvl$cvm[match(c(cvl$lambda.min, cvl$lambda.1se), cvl$lambda)],
                  cv_deviance_se = cvl$cvsd[match(c(cvl$lambda.min, cvl$lambda.1se), cvl$lambda)],
                  cv_auc = cvl_auc$cvm[match(c(cvl$lambda.min, cvl$lambda.1se), cvl_auc$lambda)],
                  n_variables = c(length(vars_min), length(vars_1se)))
wcsv(cv_info, "lasso_cv_resumen.csv")
png(file.path(FIG, "fig03_lasso_cv.png"), width = 8, height = 5, units = "in", res = 150)
plot(cvl, main = ""); title("LASSO logístico: deviance CV (10 pliegues)", line = 2.5)
dev.off()
png(file.path(FIG, "fig04_lasso_trayectorias.png"), width = 8, height = 5, units = "in", res = 150)
plot(cvl$glmnet.fit, xvar = "lambda", label = FALSE); abline(v = log(c(cvl$lambda.min, cvl$lambda.1se)), lty = 2)
title("Trayectorias de coeficientes LASSO (líneas: lambda.min y lambda.1se)", line = 2.5)
dev.off()

# Stepwise AIC (ambas direcciones) desde el modelo completo transformado
step_fit <- step(mB_t, direction = "both", trace = 0, k = 2)
vars_step <- names(coef(step_fit))[-1]
lasso_tab <- lasso_tab |> mutate(sel_stepAIC = variable %in% vars_step)
wcsv(lasso_tab, "seleccion_variables_lasso_vs_step.csv")

# -----------------------------------------------------------------------------
# 7. Modelo final parsimonioso: GLM sin penalizar con las variables de lambda.1se
# -----------------------------------------------------------------------------
vars_final <- vars_1se
# Principio jerárquico: si entra el término cuadrático de la edad, se fuerza también el lineal
if ("edad2" %in% vars_final && !"age" %in% vars_final) {
  vars_final <- c("age", vars_final)
  add_note("LASSO (lambda.1se) seleccionó edad2 pero no age; por el principio jerárquico se añade age al modelo final (si no, la U de la edad quedaría forzada a ser simétrica en torno a 40 años).")
}
final <- fit_glm(X_tr[, vars_final], y_tr)
null_m <- glm(y01 ~ 1, data = train, family = binomial)
ci_prof <- suppressMessages(confint(final))              # IC por verosimilitud perfil
coefs <- tidy(final) |>
  mutate(wald_chi2 = statistic^2, odds_ratio = exp(estimate),
         or_ic95_inf_perfil = exp(ci_prof[term, 1]), or_ic95_sup_perfil = exp(ci_prof[term, 2]),
         or_ic95_inf_wald = exp(estimate - 1.959964 * std.error), or_ic95_sup_wald = exp(estimate + 1.959964 * std.error),
         significativo_5pct = p.value < 0.05) |>
  rename(variable = term, beta = estimate, ee = std.error, wald_z = statistic, p_valor = p.value)
wcsv(coefs, "modelo_final_coeficientes.csv")

ll_f <- as.numeric(logLik(final)); ll_0 <- as.numeric(logLik(null_m)); nobs <- nrow(X_tr); k <- length(coef(final))
fit_stats <- function(m, nm) {
  ll <- as.numeric(logLik(m))
  tibble(modelo = nm, k_parametros = length(coef(m)), logLik = ll, AIC = AIC(m), BIC = BIC(m),
         mcfadden_r2 = 1 - ll / ll_0, mcfadden_r2_ajustado = 1 - (ll - length(coef(m))) / ll_0,
         nagelkerke_r2 = (1 - exp(2 * (ll_0 - ll) / nobs)) / (1 - exp(2 * ll_0 / nobs)),
         LR_chi2_vs_nulo = 2 * (ll - ll_0), LR_gl = length(coef(m)) - 1,
         LR_p = pchisq(2 * (ll - ll_0), length(coef(m)) - 1, lower.tail = FALSE))
}
comp_modelos <- bind_rows(fit_stats(mA, "A: sólo educación"), fit_stats(mB, "Completo crudo"),
                          fit_stats(mB_t, "Completo transformado"), fit_stats(step_fit, "Stepwise AIC"),
                          fit_stats(fit_glm(X_tr[, vars_min], y_tr), "GLM con vars LASSO lambda.min"),
                          fit_stats(final, "FINAL: GLM con vars LASSO lambda.1se"))

# Test LR: modelo final (anidado) vs completo transformado
lr_nested <- anova(final, mB_t, test = "LRT")
lr_final_vs_full <- tibble(chi2 = lr_nested$Deviance[2], gl = lr_nested$Df[2], p_valor = lr_nested$`Pr(>Chi)`[2])
add_note(sprintf("LR modelo final vs. completo transformado: χ²=%.1f, gl=%d, %s — con n=%d las %d variables excluidas son conjuntamente significativas, pero la ganancia predictiva es nula (ver comparacion_modelos.csv: AUC test y DeLong). Se prioriza parsimonia (criterio lambda.1se); compárese también el BIC.", lr_final_vs_full$chi2, as.integer(lr_final_vs_full$gl), fmt_p(lr_final_vs_full$p_valor), nobs, as.integer(lr_final_vs_full$gl)))
if (!"nunca_contactado" %in% vars_final) add_note("nunca_contactado no entra en el modelo final: la categoría de referencia de poutcome pasa a ser 'failure + nunca contactado' conjuntamente; interpretar poutcome_success/other frente a ese grupo.")

# VIF (car). Para dummies sueltas el VIF generalizado coincide con el VIF ordinario (gl = 1)
vif_tab <- tibble(variable = names(car::vif(final)), vif = unname(car::vif(final))) |> arrange(desc(vif))
wcsv(vif_tab, "modelo_final_vif.csv")

# GVIF (Fox & Monette) con las variables como FACTORES (no dummies sueltas).
# poutcome recodificado ('unknown' = nunca contactado) y sin el indicador nunca_contactado (sería idéntico).
gvif_calc <- function(form, nombre) {
  m <- glm(form, data = train_t, family = binomial)
  v <- car::vif(m)
  if (is.null(dim(v))) v <- cbind(GVIF = v, Df = 1, `GVIF^(1/(2*Df))` = sqrt(v))
  tibble(modelo = nombre, variable = rownames(v), GVIF = v[, "GVIF"], gl = v[, "Df"], GVIF_ajustado = v[, "GVIF^(1/(2*Df))"],
         GVIF_ajustado_al_cuadrado = v[, "GVIF^(1/(2*Df))"]^2)   # comparable con el umbral VIF (5 o 10)
}
gvif_tab <- bind_rows(
  gvif_calc(y01 ~ age + edad2 + balance_w_k + campaign_log + previous_log + job + marital + education + housing + loan + contact + month + poutcome,
            "final (variables del modelo final como factores completos)"),
  gvif_calc(y01 ~ age + edad2 + balance_w_k + day + campaign_log + pdays_log + previous_log + job + marital + education + default +
              housing + loan + contact + month + poutcome, "completo transformado (factores)")) |>
  arrange(modelo, desc(GVIF_ajustado))
wcsv(gvif_tab, "gvif.csv")
add_note(sprintf("GVIF (car::vif con factores completos): máx. GVIF^(1/(2·gl)) en el modelo final = %.2f (%s); al cuadrado = %.2f, justo bajo el umbral habitual de 5 (previous_log comparte información con poutcome: ambos describen campañas previas). Colinealidad moderada, sin impacto en la predicción.",
                 max(gvif_tab$GVIF_ajustado[grepl("^final", gvif_tab$modelo)]),
                 gvif_tab$variable[grepl("^final", gvif_tab$modelo)][which.max(gvif_tab$GVIF_ajustado[grepl("^final", gvif_tab$modelo)])],
                 max(gvif_tab$GVIF_ajustado_al_cuadrado[grepl("^final", gvif_tab$modelo)])))
if (max(vif_tab$vif) > 5) add_note(sprintf("VIF > 5 en: %s (esperable entre age y edad2, o pdays_log/nunca_contactado/previous_log, que son funciones del mismo historial de contacto); no afecta a la predicción, sí a la interpretación individual de esos coeficientes.",
                                         paste(sprintf("%s=%.1f", vif_tab$variable[vif_tab$vif > 5], vif_tab$vif[vif_tab$vif > 5]), collapse = ", ")))

# -----------------------------------------------------------------------------
# 8. Calibración: Hosmer–Lemeshow (10 grupos, implementación manual)
# -----------------------------------------------------------------------------
hosmer_lemeshow <- function(y, p, g = 10) {
  grupo <- cut(p, breaks = unique(quantile(p, probs = seq(0, 1, length.out = g + 1))), include.lowest = TRUE, labels = FALSE)
  tab <- tibble(y = y, p = p, grupo = grupo) |> group_by(grupo) |>
    summarise(n = n(), obs_1 = sum(y), esp_1 = sum(p), obs_0 = n - obs_1, esp_0 = n - esp_1,
              p_media = mean(p), tasa_obs = mean(y), p_min = min(p), p_max = max(p))
  chi2 <- sum((tab$obs_1 - tab$esp_1)^2 / tab$esp_1 + (tab$obs_0 - tab$esp_0)^2 / tab$esp_0)
  gl <- nrow(tab) - 2
  list(tabla = tab, chi2 = chi2, gl = gl, p = pchisq(chi2, gl, lower.tail = FALSE))
}
p_tr <- predict(final, type = "response"); p_te <- predict(final, newdata = X_te, type = "response")
hl_tr <- hosmer_lemeshow(y_tr, p_tr); hl_te <- hosmer_lemeshow(y_te, p_te)
calib <- bind_rows(hl_tr$tabla |> mutate(muestra = "train"), hl_te$tabla |> mutate(muestra = "test"))
wcsv(calib, "calibracion_hosmer_lemeshow_tabla.csv")
hl_res <- tibble(muestra = c("train", "test"), chi2 = c(hl_tr$chi2, hl_te$chi2), gl = c(hl_tr$gl, hl_te$gl), p_valor = c(hl_tr$p, hl_te$p))
wcsv(hl_res, "calibracion_hosmer_lemeshow_test.csv")
add_note(sprintf("Hosmer–Lemeshow (10 grupos, manual; ResourceSelection no instalado): train χ²=%.2f (gl=%d, %s), test χ²=%.2f (gl=%d, %s). Con n≈%d el test tiene mucha potencia: desviaciones pequeñas salen significativas; mirar también la tabla/gráfico de calibración.",
                 hl_tr$chi2, hl_tr$gl, fmt_p(hl_tr$p), hl_te$chi2, hl_te$gl, fmt_p(hl_te$p), nobs))
p <- ggplot(calib, aes(p_media, tasa_obs, colour = muestra)) + geom_abline(linetype = 2, colour = "grey50") +
  geom_point(aes(size = n)) + geom_line() + scale_x_continuous(labels = pct) + scale_y_continuous(labels = pct) +
  scale_size_continuous(range = c(1.5, 4), guide = "none") +
  labs(title = "Calibración por deciles de probabilidad (Hosmer–Lemeshow)",
       subtitle = sprintf("HL train: χ²=%.1f, %s · HL test: χ²=%.1f, %s", hl_tr$chi2, fmt_p(hl_tr$p), hl_te$chi2, fmt_p(hl_te$p)),
       x = "Probabilidad media predicha", y = "Tasa observada de suscripción", colour = NULL)
gsave(p, "fig05_calibracion.png", 7, 6)

# -----------------------------------------------------------------------------
# 9. Rendimiento en test: histogramas, ROC/AUC (DeLong), matrices de confusión
# -----------------------------------------------------------------------------
p <- tibble(p = p_te, clase = factor(ifelse(y_te == 1, "Suscribe (yes)", "No suscribe (no)"))) |>
  ggplot(aes(p, fill = clase)) + geom_histogram(bins = 50, alpha = 0.6, position = "identity") +
  scale_fill_manual(values = c("grey50", "#1f5f99")) + scale_x_continuous(labels = pct) +
  facet_wrap(~clase, ncol = 1, scales = "free_y") +
  labs(title = "Histograma de probabilidades estimadas (test)", x = "P(y = yes) estimada", y = "Frecuencia", fill = NULL) +
  theme(legend.position = "none")
gsave(p, "fig06_histograma_probabilidades.png", 8, 6)

roc_tr <- roc(y_tr, p_tr, levels = c(0, 1), direction = "<", quiet = TRUE)
roc_te <- roc(y_te, p_te, levels = c(0, 1), direction = "<", quiet = TRUE)
auc_ci <- ci.auc(roc_te, method = "delong")
auc_ci_tr <- ci.auc(roc_tr, method = "delong")

# Umbral de Youden elegido en TRAIN y aplicado a test
youden <- coords(roc_tr, "best", best.method = "youden", ret = c("threshold", "sensitivity", "specificity"), transpose = FALSE)[1, ]
thr_youden <- youden$threshold

metricas <- function(y, p, thr) {
  pred <- as.integer(p >= thr)
  TP <- sum(pred == 1 & y == 1); FP <- sum(pred == 1 & y == 0); TN <- sum(pred == 0 & y == 0); FN <- sum(pred == 0 & y == 1)
  sens <- TP / (TP + FN); spec <- TN / (TN + FP); ppv <- ifelse(TP + FP > 0, TP / (TP + FP), NA); npv <- TN / (TN + FN)
  tibble(umbral = thr, TP, FP, TN, FN, sensibilidad = sens, especificidad = spec, VPP_precision = ppv, VPN = npv,
         accuracy = (TP + TN) / length(y), F1 = ifelse(is.na(ppv) | ppv + sens == 0, NA, 2 * ppv * sens / (ppv + sens)),
         balanced_accuracy = (sens + spec) / 2, pct_predichos_yes = mean(pred))
}
cm_main <- bind_rows(metricas(y_te, p_te, 0.5) |> mutate(criterio = "0,5 (por defecto)"),
                     metricas(y_te, p_te, thr_youden) |> mutate(criterio = "Youden (elegido en train)"),
                     metricas(y_tr, p_tr, 0.5) |> mutate(criterio = "0,5 — TRAIN (referencia)"),
                     metricas(y_tr, p_tr, thr_youden) |> mutate(criterio = "Youden — TRAIN (referencia)")) |>
  relocate(criterio)
wcsv(cm_main, "matriz_confusion_metricas.csv")
umbrales <- map_dfr(seq(0.05, 0.95, by = 0.05), ~ metricas(y_te, p_te, .x))
wcsv(umbrales, "metricas_por_umbral_test.csv")

# Comparación de AUC en test entre modelos (DeLong pareado frente al final)
auc_modelo <- function(m, X, nm) {
  pp <- if (inherits(m, "cv.glmnet")) as.numeric(predict(m, newx = as.matrix(X), s = nm$s, type = "response")) else predict(m, newdata = X, type = "response")
  r <- roc(y_te, pp, levels = c(0, 1), direction = "<", quiet = TRUE); ci <- ci.auc(r, method = "delong")
  tst <- roc.test(roc_te, r, method = "delong", paired = TRUE)
  tibble(modelo = nm$nombre, auc_test = as.numeric(auc(r)), auc_ic95_inf = ci[1], auc_ic95_sup = ci[3],
         delong_p_vs_final = if (identical(pp, p_te)) NA_real_ else tst$p.value)
}
auc_comp <- bind_rows(
  auc_modelo(mA, X_raw_te, list(nombre = "A: sólo educación")),
  auc_modelo(mB, X_raw_te, list(nombre = "Completo crudo")),
  auc_modelo(mB_t, X_te, list(nombre = "Completo transformado")),
  auc_modelo(step_fit, X_te, list(nombre = "Stepwise AIC")),
  auc_modelo(cvl, X_te, list(nombre = "LASSO penalizado lambda.min", s = "lambda.min")),
  auc_modelo(cvl, X_te, list(nombre = "LASSO penalizado lambda.1se", s = "lambda.1se")),
  auc_modelo(final, X_te, list(nombre = "FINAL: GLM con vars LASSO lambda.1se")))
comp_modelos <- comp_modelos |> left_join(auc_comp, by = "modelo")
comp_modelos <- bind_rows(comp_modelos, auc_comp |> filter(!modelo %in% comp_modelos$modelo))
wcsv(comp_modelos, "comparacion_modelos.csv")

roc_df <- tibble(fpr = 1 - roc_te$specificities, tpr = roc_te$sensitivities) |> arrange(fpr, tpr)
wcsv(roc_df, "roc_curva_test.csv")
p <- ggplot(roc_df, aes(fpr, tpr)) + geom_abline(linetype = 2, colour = "grey50") + geom_path(colour = "#1f5f99", linewidth = 1) +
  annotate("point", x = 1 - cm_main$especificidad[2], y = cm_main$sensibilidad[2], colour = "#c0392b", size = 3) +
  annotate("text", x = 1 - cm_main$especificidad[2] + 0.02, y = cm_main$sensibilidad[2] - 0.05, hjust = 0,
           label = sprintf("Youden (train): umbral %.3f", thr_youden), colour = "#c0392b", size = 3.3) +
  coord_equal() + scale_x_continuous(labels = pct) + scale_y_continuous(labels = pct) +
  labs(title = "Curva ROC (test)", subtitle = sprintf("AUC = %.3f (IC95%% DeLong %.3f–%.3f)", auc(roc_te), auc_ci[1], auc_ci[3]),
       x = "1 − Especificidad", y = "Sensibilidad")
gsave(p, "fig07_roc_test.png", 6.5, 6.5)
p <- umbrales |> select(umbral, sensibilidad, especificidad, VPP_precision, F1, balanced_accuracy) |> pivot_longer(-umbral) |>
  ggplot(aes(umbral, value, colour = name)) + geom_line() + geom_vline(xintercept = c(0.5, thr_youden), linetype = 2, colour = "grey50") +
  scale_y_continuous(labels = pct) + labs(title = "Métricas según umbral de clasificación (test)", subtitle = "Líneas verticales: 0,5 y umbral de Youden",
                                          x = "Umbral", y = NULL, colour = NULL)
gsave(p, "fig08_metricas_umbral.png")

# -----------------------------------------------------------------------------
# 10. Lift / ganancias por decil (test) y escenario de negocio
# -----------------------------------------------------------------------------
tasa_base <- mean(y_te)
deciles <- tibble(y = y_te, p = p_te) |> mutate(decil = ntile(-p, 10)) |>
  group_by(decil) |> summarise(n = n(), suscriptores = sum(y), tasa = mean(y), p_media = mean(p), p_min = min(p), p_max = max(p)) |>
  mutate(lift = tasa / tasa_base, n_acum = cumsum(n), pct_clientes_acum = n_acum / sum(n),
         suscriptores_acum = cumsum(suscriptores), pct_suscriptores_capturados = suscriptores_acum / sum(suscriptores),
         tasa_acum = suscriptores_acum / n_acum, lift_acum = tasa_acum / tasa_base)
wcsv(deciles, "lift_ganancias_deciles_test.csv")
gains_plot <- bind_rows(tibble(pct_clientes_acum = 0, pct_suscriptores_capturados = 0), deciles |> select(pct_clientes_acum, pct_suscriptores_capturados))
p <- ggplot(gains_plot, aes(pct_clientes_acum, pct_suscriptores_capturados)) +
  geom_abline(linetype = 2, colour = "grey50") + geom_line(colour = "#1f5f99", linewidth = 1) + geom_point(colour = "#1f5f99") +
  geom_text(data = deciles, aes(label = percent(pct_suscriptores_capturados, 1)), vjust = -0.8, size = 3) +
  scale_x_continuous(labels = pct, breaks = seq(0, 1, 0.1), limits = c(0, 1)) + scale_y_continuous(labels = pct, limits = c(0, 1.05)) +
  labs(title = "Curva de ganancias acumuladas (test)", subtitle = "Clientes ordenados por probabilidad predicha; diagonal = llamar al azar",
       x = "% de clientes llamados", y = "% de suscriptores captados")
gsave(p, "fig09_ganancias_deciles.png", 7, 5.5)
p <- ggplot(deciles, aes(factor(decil), lift)) + geom_col(fill = "#1f5f99") + geom_hline(yintercept = 1, linetype = 2) +
  geom_text(aes(label = sprintf("%.1f×", lift)), vjust = -0.3, size = 3) +
  labs(title = "Lift por decil (test)", subtitle = sprintf("Tasa base = %.1f%%", 100 * tasa_base), x = "Decil (1 = mayor probabilidad)", y = "Lift")
gsave(p, "fig10_lift_deciles.png", 7, 5)

# Supuestos de negocio (PARÁMETROS — supuesto, verificar con el banco)
supuestos <- tibble(parametro = c("coste_por_llamada_eur", "margen_por_suscripcion_eur", "base_clientes_campana"),
                    valor = c(5, 100, 45211),
                    estado = c("supuesto — verificar", "supuesto — verificar", "dato (tamaño del dataset)"),
                    descripcion = c("Coste operativo medio de un contacto telefónico", "Valor/margen esperado de un depósito a plazo contratado",
                                    "Clientes sobre los que se escala el escenario"))
wcsv(supuestos, "supuestos_negocio.csv")
cpl <- supuestos$valor[1]; val <- supuestos$valor[2]; N <- supuestos$valor[3]
escenario <- deciles |> transmute(pct_llamado = pct_clientes_acum, pct_suscriptores_capturados, tasa_conversion = tasa_acum, lift_acum) |>
  mutate(llamadas = round(N * pct_llamado), suscripciones_esperadas = llamadas * tasa_conversion,
         coste_eur = llamadas * cpl, ingreso_eur = suscripciones_esperadas * val, beneficio_eur = ingreso_eur - coste_eur,
         coste_por_suscripcion_eur = coste_eur / suscripciones_esperadas,
         beneficio_marginal_decil_eur = beneficio_eur - lag(beneficio_eur, default = 0))
wcsv(escenario, "escenario_negocio.csv")
umbral_rentable <- cpl / val
add_note(sprintf("Escenario de negocio con supuestos (coste llamada %g €, margen por suscripción %g €: supuesto — verificar). Umbral de rentabilidad: llamar si P(yes) > coste/margen = %.3f. Cambiar supuestos_negocio.csv cambia el decil óptimo.", cpl, val, umbral_rentable))
add_note("El dataset es de campañas 2008–2010 (Portugal, crisis financiera); 'month' y 'contact' reflejan el calendario/canal de la campaña, no sólo rasgos del cliente: su efecto puede no trasladarse a campañas futuras.")

# -----------------------------------------------------------------------------
# 11. summary.json
# -----------------------------------------------------------------------------
cf <- function(v) coefs |> filter(variable == v)
top_or <- coefs |> filter(variable != "(Intercept)", significativo_5pct) |> arrange(desc(abs(beta))) |> slice_head(n = 10) |>
  transmute(variable, odds_ratio, ic95 = map2(or_ic95_inf_perfil, or_ic95_sup_perfil, c), p_valor)
fs_final <- comp_modelos |> filter(modelo == "FINAL: GLM con vars LASSO lambda.1se")
dec <- function(k) deciles |> filter(decil == k)
summary_list <- list(
  proyecto = "Bank Marketing — regresión logística (y = contrata depósito a plazo)",
  datos = list(n_total = nrow(datos), n_train = nrow(train), n_test = nrow(test), tasa_yes_total = mean(datos$y01),
               tasa_yes_train = mean(y_tr), tasa_yes_test = mean(y_te), duration_eliminada = TRUE),
  eda_top_asociaciones_categoricas = eda_cat |> select(variable, chi2, gl, p_valor, cramer_v) |> slice_head(n = 5),
  eda_numericas = eda_num |> select(variable, media_yes, media_no, welch_p, mann_whitney_p, cohen_d, rank_biserial),
  confusion_educacion = c(conf_res, list(
    OR_modelo_final = cf("education_tertiary")$odds_ratio,
    OR_modelo_final_ic95_perfil = c(cf("education_tertiary")$or_ic95_inf_perfil, cf("education_tertiary")$or_ic95_sup_perfil),
    p_valor_modelo_final = cf("education_tertiary")$p_valor)),
  lasso = list(lambda_min = cvl$lambda.min, lambda_1se = cvl$lambda.1se, n_vars_min = length(vars_min), n_vars_1se = length(vars_1se),
               vars_1se = vars_1se, vars_excluidas_1se = setdiff(names(X_tr), vars_1se), cv_auc_lambda_1se = cv_info$cv_auc[2]),
  stepwise_aic = list(n_vars = length(vars_step), vars_excluidas = setdiff(names(X_tr), vars_step)),
  modelo_final = list(
    especificacion = "GLM logit sin penalizar con las variables seleccionadas por LASSO (lambda.1se) + age por principio jerárquico si procede",
    k_parametros = k, logLik = ll_f, AIC = AIC(final),
    LR_vs_nulo = list(chi2 = 2 * (ll_f - ll_0), gl = k - 1, p_valor = pchisq(2 * (ll_f - ll_0), k - 1, lower.tail = FALSE)),
    LR_vs_completo_transformado = as.list(lr_final_vs_full),
    variables = vars_final,
    mcfadden_r2 = 1 - ll_f / ll_0, nagelkerke_r2 = fs_final$nagelkerke_r2,
    vif_max = list(variable = vif_tab$variable[1], vif = vif_tab$vif[1]),
    gvif_final = gvif_tab |> filter(grepl("^final", modelo)) |> select(variable, GVIF, gl, GVIF_ajustado),
    top_odds_ratios_significativos = top_or),
  calibracion_hosmer_lemeshow = list(train = list(chi2 = hl_tr$chi2, gl = hl_tr$gl, p_valor = hl_tr$p),
                                     test = list(chi2 = hl_te$chi2, gl = hl_te$gl, p_valor = hl_te$p)),
  rendimiento_test = list(
    auc = as.numeric(auc(roc_te)), auc_ic95_delong = c(auc_ci[1], auc_ci[3]),
    auc_train = as.numeric(auc(roc_tr)), auc_train_ic95 = c(auc_ci_tr[1], auc_ci_tr[3]),
    umbral_youden_train = thr_youden,
    umbral_0.5 = as.list(cm_main |> filter(criterio == "0,5 (por defecto)") |> select(-criterio)),
    umbral_youden = as.list(cm_main |> filter(criterio == "Youden (elegido en train)") |> select(-criterio))),
  comparacion_auc_modelos = auc_comp,
  lift = list(tasa_base_test = tasa_base, lift_decil1 = dec(1)$lift, tasa_decil1 = dec(1)$tasa,
              captura_top10 = dec(1)$pct_suscriptores_capturados, captura_top20 = dec(2)$pct_suscriptores_capturados,
              captura_top30 = dec(3)$pct_suscriptores_capturados, captura_top50 = dec(5)$pct_suscriptores_capturados),
  negocio = list(supuestos = supuestos, umbral_rentabilidad_prob = umbral_rentable,
                 pct_llamado_beneficio_maximo = escenario$pct_llamado[which.max(escenario$beneficio_eur)],
                 beneficio_maximo_eur = max(escenario$beneficio_eur), beneficio_llamar_a_todos_eur = tail(escenario$beneficio_eur, 1)),
  notes = notes
)
write_json(summary_list, file.path(RES, "summary.json"), auto_unbox = TRUE, pretty = TRUE, digits = 8, na = "null")
cat("OK — bank_logistic: resultados en", RES, "\n")

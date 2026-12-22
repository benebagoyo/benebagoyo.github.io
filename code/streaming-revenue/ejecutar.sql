.bail on
-- la línea anterior detiene todo si algo falla
SET preserve_insertion_order = false; -- reduce la memoria necesaria
SET memory_limit = '5GB'; -- si necesita más, usa el disco
.read sql/01_cargar.sql
-- carga los pagos originales
.read sql/02_modelo.sql
-- construye los periodos de suscripción
.read sql/03_kpis.sql
-- calcula los KPIs mensuales
.read sql/04_comprobar.sql
-- detiene el proceso si algo no cuadra
.read sql/05_exportar.sql
-- guarda las tablas para Tableau
.read sql/08_ajustar.sql
-- añade la serie ajustada por la interrupción de cobros

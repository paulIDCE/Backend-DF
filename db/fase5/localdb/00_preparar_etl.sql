/* =====================================================================================
   Fase 5 · LocalDB · 00 — Prepara la base de prueba para el segmento por mes (nunca en el servidor)

   Ejecutar justo después de db/fase3/localdb/00_base_minima.sql y antes de la fase 0:
     - Ifi con IFIID IDENTITY, como en el servidor (los ETL insertan entidades nuevas);
     - dos cooperativas con su RUC real, para que 02_segmentos_historicos.sql las encuentre:
         1004 JEP (0190115798001): Ifi.Segmento 0 (por Tamaño, "Sin Segmento"); en el .sav, S1;
         1005 San José SJ (0190325180001): Ifi.Segmento 5; en el .sav, S4, falta 2025-07 y en
              2026 trae un valor inválido (arrastre);
     - sus saldos: cuenta 1 = 1 000 M (JEP) y 10 M (San José) en los 26 meses de la base;
     - B11Temp con las columnas del servidor, dbo.fn_fechaid y dbo.sp_etl_bce como en el servidor.
   ===================================================================================== */
IF SERVERPROPERTY('IsLocalDB') IS NULL OR SERVERPROPERTY('IsLocalDB') <> 1
    THROW 50090, N'Script de prueba: solo para LocalDB.', 1;
GO
USE idce_bco_coop;
GO
SET NOCOUNT ON;

SELECT * INTO #ifi FROM dbo.Ifi;
DROP TABLE dbo.Ifi;
CREATE TABLE dbo.Ifi (IFIID int IDENTITY(1, 1) NOT NULL PRIMARY KEY, Ruc varchar(15) NOT NULL, Nombre varchar(256) NULL,
                      TipoEntidad varchar(8) NULL, Segmento smallint NULL);
SET IDENTITY_INSERT dbo.Ifi ON;
INSERT INTO dbo.Ifi (IFIID, Ruc, Nombre, TipoEntidad, Segmento)
SELECT IFIID, Ruc, Nombre, TipoEntidad, Segmento FROM #ifi
UNION ALL SELECT 1004, '0190115798001', 'COAC. JUVENTUD ECUATORIANA PROGRESISTA LIMITADA', 'COOP', 0
UNION ALL SELECT 1005, '0190325180001', 'COAC. SAN JOSE SJ', 'COOP', 5;
SET IDENTITY_INSERT dbo.Ifi OFF;

INSERT INTO dbo.B11 (FechaID, IFIID, CuentaID, Saldo)
SELECT f.FechaID, e.IFIID, 1, e.Saldo
FROM (SELECT DISTINCT FechaID FROM dbo.B11) AS f
CROSS JOIN (VALUES (1004, 1000e6), (1005, 10e6)) AS e (IFIID, Saldo);

CREATE TABLE dbo.B11Temp (
    fecha date NULL, Tipoentidad varchar(255) NULL, cod_tipo_entidad float NULL, segmento varchar(255) NULL,
    cod_entidad varchar(255) NULL, cod_ifi float NULL, Nom_Efi varchar(255) NULL, Tamano varchar(255) NULL,
    cod_tamano varchar(255) NULL, RUC varchar(255) NULL, cuenta varchar(255) NULL, valor float NULL,
    fechaid int NULL, escuenta bit NULL);
GO
CREATE OR ALTER FUNCTION dbo.fn_fechaid (@i_fecha date)
RETURNS int
AS
BEGIN
    RETURN DATEDIFF(day, '19500101', @i_fecha);
END
GO
-- dbo.sp_etl_bce como está en el servidor (sin el script R de la cabecera ni el 'with encryption'
-- comentado). La fase 5 no lo modifica; las pruebas lo usan como la carga sin segmento por mes.
CREATE OR ALTER PROCEDURE dbo.sp_etl_bce
--with encryption
AS
BEGIN
	set nocount on;

	declare
	@w_fechaid int
	declare @dffechas table(fechaid int)
	declare @df table(ruc varchar(15), razonsocial varchar(256), tipoentidad varchar(16), segmento varchar(16))
	declare @dfnew table(ruc varchar(15), razonsocial varchar(256), tipoentidad varchar(16), segmento varchar(16))

	delete B11Temp
	where cuenta like '6%' or cuenta like '7%'

	update B11Temp set
	segmento = case
	when Tamano = 'Segmento 1' then '1'
	when Tamano = 'Segmento 2' then '2'
	when Tamano = 'Segmento 3' then '3'
	when Tamano = 'Segmento 4' then '4'
	when Tamano = 'Segmento 5' then '5'
	when Tamano = 'Sin Segmento' then '0' else '0' end
	where TipoEntidad = 'Coop'

	update B11Temp set
	segmento = case
	when Tamano = 'Banco Privado Grande' then '1'
	when Tamano = 'Banco Privado Mediano' then '2'
	when Tamano like 'Banco Privado Peque%' then '3' else '0' end   -- servidor: = 'Banco Privado Pequeño'
	where TipoEntidad = 'BP'

	update B11Temp set
	segmento = '0'
	where TipoEntidad in ('PU','MU')

	insert into @df(ruc, razonsocial, tipoentidad, segmento)
	select RUC, max(Nom_Efi), max(upper(Tipoentidad)), max(segmento)
	from B11Temp
	group by RUC

	insert into @dfnew(ruc, razonsocial, tipoentidad, segmento)
	select ruc, razonsocial, tipoentidad, segmento
	from @df
	where ruc not in
	(select Ruc from Ifi)

	insert into Ifi(Ruc, Nombre, TipoEntidad, Segmento)
	select ruc, razonsocial, tipoentidad, segmento from @dfnew

	update B11Temp set fechaid = dbo.fn_fechaid(EOMONTH(fecha))
	update B11Temp set escuenta = case when substring(cuenta,1,1) in ('1','2','3','4','5','6','7')  then 1 else 0 end

	insert into @dffechas(fechaid)
	select distinct fechaid from B11Temp

	--Balance
	declare FCursor cursor for
	select fechaid
	from @dffechas
	order by fechaid
	open FCursor
	fetch next from FCursor
	into @w_fechaid

	while @@fetch_status = 0
	begin
		delete B11
		where FechaID = @w_fechaid

		insert into B11(FechaID, IFIID, CuentaID, Saldo)
		select b.fechaid, i.IFIID, b.cuenta, b.valor
		from B11Temp b, Ifi i
		where b.RUC = i.Ruc and b.fechaid = @w_fechaid and b.escuenta = 1

		fetch next from FCursor
		into @w_fechaid
	end
	close FCursor
	deallocate FCursor

	--Indicadores
	declare FCursor cursor for
	select fechaid
	from @dffechas
	order by fechaid
	open FCursor
	fetch next from FCursor
	into @w_fechaid

	while @@fetch_status = 0
	begin
		delete IndicadorData
		where FechaID = @w_fechaid

		insert into IndicadorData(FechaID, IFIID, IndicadorFinID, valor)
		select b.fechaid, i.IFIID, t.IndicadorFinID, b.valor
		from B11Temp b, Ifi i, IndicadorFin t
		where b.RUC = i.Ruc and b.fechaid = @w_fechaid and b.cuenta = t.Codigo

		fetch next from FCursor
		into @w_fechaid
	end
	close FCursor
	deallocate FCursor

	dbcc SHRINKFILE (idce_bco_coop_Log, 1);

end
GO
GO
PRINT N'00_preparar_etl: OK';
GO

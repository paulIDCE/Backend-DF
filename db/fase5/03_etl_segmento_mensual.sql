/* =====================================================================================
   Fase 5 · 03 — dbo.sp_etl_bce_v2: la carga mensual con el segmento de cada entidad en cada mes

   dbo.sp_etl_bce NO se modifica. Desde la fase 5 la carga se hace así:
     1. el script R de siempre (está en la cabecera de dbo.sp_etl_bce) llena B11Temp;
     2. EXEC dbo.sp_etl_bce_v2;   -- en lugar de EXEC dbo.sp_etl_bce

   Hace lo mismo que dbo.sp_etl_bce, con estos cambios (marcados con "Fase 5" en el código):
     1. No reemplaza el `segmento` de las cooperativas por su Tamaño: usa el del .sav (S1…S5).
        Bancos, mutualistas y banca pública siguen igual (Tamaño del mes y 0).
     2. Antes de cargar los saldos de cada mes, guarda el segmento del mes en dbo.IfiPeriodo:
          - valor válido en el .sav            → ese segmento (Origen SAV; corrige el que hubiera);
          - valor inválido (p. ej. 'CA', vacío) → se conserva la fila que ya exista; si no hay,
            el segmento del mes anterior (ARRASTRE) o, si tampoco, el de Ifi (IFI).
        Una fila SAV solo la cambia otro valor válido del .sav: volver a correr la carga con filas
        viejas de B11Temp (que ya traían el segmento reemplazado por Tamaño) no deshace la carga
        histórica de 02_segmentos_historicos.sql.
     3. Las entidades nuevas entran a Ifi con el segmento de su último mes válido.
     4. Repara: si algún mes de B11 quedó sin segmento (p. ej. porque se cargó con el
        dbo.sp_etl_bce original, que no escribe IfiPeriodo), le pone el del mes anterior o el de
        Ifi. Sin esa fila, los saldos de esa entidad y mes no entran en ningún sector, ni en el
        Sistema. Se puede correr con B11Temp vacío solo para reparar.
     5. Al final, Ifi.Segmento de cada cooperativa = segmento de su último mes (informativo:
        los sectores usan IfiPeriodo).
     6. SET XACT_ABORT ON: un error detiene el procedimiento en vez de seguir con datos a medias.
     7. DBCC SHRINKFILE solo si existe el archivo de log con ese nombre.

   Requiere 01_segmento_mensual.sql (dbo.IfiPeriodo).
   ===================================================================================== */
USE idce_bco_coop;
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
IF OBJECT_ID(N'dbo.IfiPeriodo') IS NULL
    THROW 50054, N'Falta dbo.IfiPeriodo: ejecutar antes 01_segmento_mensual.sql.', 1;
GO

CREATE OR ALTER PROCEDURE dbo.sp_etl_bce_v2
AS
BEGIN
	-- El script R que llena B11Temp es el de dbo.sp_etl_bce (no cambia).

	set nocount on;
	set xact_abort on;   -- Fase 5

	declare
	@w_fechaid int,
	@reparadas int   -- Fase 5
	declare @dffechas table(fechaid int)
	declare @df table(ruc varchar(15), razonsocial varchar(256), tipoentidad varchar(16))
	-- Fase 5: segmento de cada entidad en cada mes de la carga (NULL = el .sav no trae uno válido)
	declare @seg table(ruc varchar(15) not null, fechaid int not null, segmento smallint null, primary key (ruc, fechaid))

	delete B11Temp
	where cuenta like '6%' or cuenta like '7%'

	-- Fase 5: el segmento de las cooperativas ya no se reemplaza por Tamaño; se usa el del .sav (S1…S5).

	update B11Temp set
	segmento = case
	when Tamano like 'Banco Privado Grande%' then '1'
	when Tamano like 'Banco Privado Mediano%' then '2'
	when Tamano like 'Banco Privado Peque%' then '3' else '0' end
	where TipoEntidad = 'BP'

	update B11Temp set
	segmento = '0'
	where TipoEntidad in ('PU','MU')

	update B11Temp set fechaid = dbo.fn_fechaid(EOMONTH(fecha))
	update B11Temp set escuenta = case when substring(cuenta,1,1) in ('1','2','3','4','5','6','7')  then 1 else 0 end

	-- Fase 5: segmento del mes. Cooperativas: solo S1…S5 es válido (un dígito es de una carga
	-- anterior a la fase 5, ya reemplazado por Tamaño, y no se toma). Bancos y demás: el dígito de arriba.
	insert into @seg(ruc, fechaid, segmento)
	select RUC, fechaid,
		case when max(upper(Tipoentidad)) = 'COOP'
			then max(case when ltrim(rtrim(segmento)) like 'S[1-5]' then cast(substring(ltrim(rtrim(segmento)), 2, 1) as smallint) end)
			else isnull(max(try_cast(segmento as smallint)), 0) end
	from B11Temp
	where RUC is not null and fechaid is not null
	group by RUC, fechaid

	insert into @df(ruc, razonsocial, tipoentidad)
	select RUC, max(Nom_Efi), max(upper(Tipoentidad))
	from B11Temp
	where RUC is not null
	group by RUC

	-- Fase 5: las entidades nuevas entran con el segmento de su último mes válido
	insert into Ifi(Ruc, Nombre, TipoEntidad, Segmento)
	select d.ruc, d.razonsocial, d.tipoentidad, isnull(u.segmento, 0)
	from @df d
	outer apply (select top (1) s.segmento from @seg s
	             where s.ruc = d.ruc and s.segmento is not null order by s.fechaid desc) u
	where d.ruc not in (select Ruc from Ifi)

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
		-- Fase 5: segmento del mes, antes de los saldos (la vista de sectores une B11 con IfiPeriodo).
		-- Una fila SAV solo la reemplaza otro valor válido; las demás se recalculan.
		merge dbo.IfiPeriodo as p
		using (
			select i.IFIID,
				coalesce(s.segmento, a.Segmento, i.Segmento, 0) as Segmento,
				case when s.segmento is not null then 'SAV'
				     when a.Segmento is not null then 'ARRASTRE' else 'IFI' end as Origen
			from @seg s
			inner join Ifi i on i.Ruc = s.ruc
			outer apply (select top (1) x.Segmento from dbo.IfiPeriodo x
			             where x.IFIID = i.IFIID and x.FechaID < @w_fechaid and x.Origen <> 'IFI'
			             order by x.FechaID desc) a
			where s.fechaid = @w_fechaid
		) as n
		on p.IFIID = n.IFIID and p.FechaID = @w_fechaid
		when matched and (
				(n.Origen = 'SAV' and (p.Origen <> 'SAV' or p.Segmento <> n.Segmento))
				or (p.Origen <> 'SAV' and n.Origen <> 'IFI' and (p.Origen <> n.Origen or p.Segmento <> n.Segmento)))
			then update set Segmento = n.Segmento, Origen = n.Origen
		when not matched by target
			then insert (IFIID, FechaID, Segmento, Origen) values (n.IFIID, @w_fechaid, n.Segmento, n.Origen);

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

	-- Fase 5: reparar meses de B11 sin segmento (cargados con el sp_etl_bce original o a mano)
	insert into dbo.IfiPeriodo (IFIID, FechaID, Segmento, Origen)
	select x.IFIID, x.FechaID, coalesce(a.Segmento, i.Segmento, 0),
		case when a.Segmento is not null then 'ARRASTRE' else 'IFI' end
	from (select distinct b.FechaID, b.IFIID from B11 b) x
	inner join Ifi i on i.IFIID = x.IFIID
	outer apply (select top (1) p.Segmento from dbo.IfiPeriodo p
	             where p.IFIID = x.IFIID and p.FechaID < x.FechaID and p.Origen <> 'IFI'
	             order by p.FechaID desc) a
	where not exists (select 1 from dbo.IfiPeriodo p where p.IFIID = x.IFIID and p.FechaID = x.FechaID)
	set @reparadas = @@rowcount
	if @reparadas > 0
		print concat(N'sp_etl_bce_v2: ', @reparadas, N' entidades y meses de B11 sin segmento recibieron el del mes anterior o el de Ifi')

	-- Fase 5: Ifi.Segmento de las cooperativas = segmento de su último mes (informativo)
	update i set Segmento = u.Segmento
	from Ifi i
	cross apply (select top (1) p.Segmento from dbo.IfiPeriodo p
	             where p.IFIID = i.IFIID and p.Origen <> 'IFI' order by p.FechaID desc) u
	where i.TipoEntidad = 'COOP' and (i.Segmento is null or i.Segmento <> u.Segmento)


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

	-- Fase 5: solo si la base tiene ese archivo de log
	if exists (select 1 from sys.database_files where name = N'idce_bco_coop_Log')
		dbcc SHRINKFILE (idce_bco_coop_Log, 1);

end
GO
PRINT N'==> 03_etl_segmento_mensual: dbo.sp_etl_bce_v2 creado (dbo.sp_etl_bce sin cambios)';
GO

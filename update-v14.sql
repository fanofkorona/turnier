-- Weitere Dashboard-Widgets
alter table anmeldungen add column erstellt timestamptz not null default now();
drop function meine_ergebnisse();
create function meine_ergebnisse() returns table(turnier bigint,titel text,datum timestamptz,disziplin text,dname text,verband text,klasse text,punkte numeric,zehner int,innenzehner int,vermerk text,platz bigint,teilnehmer bigint,einheit text,wertung text)
language sql stable security definer set search_path=public as $$
 select x.turnier,x.titel,x.datum,x.disziplin,x.dname,x.verband,x.klasse,x.punkte,x.zehner,x.innenzehner,x.vermerk,x.platz,x.teiln,x.einheit,x.wertung from (
  select a.turnier,tu.titel,coalesce(s.start,tu.frist) as datum,a.disziplin,d.name as dname,d.verband,coalesce(a.klasse,'Ohne Klasse') as klasse,a.ergebnis as punkte,a.zehner,a.innenzehner,a.vermerk,a.nutzer,tu.einheit,tu.wertung,
   case when a.vermerk is null then rank() over(partition by a.turnier,a.disziplin,a.klasse,(a.vermerk is null)
    order by (case when tu.wertung='niedrig' then -a.ergebnis else a.ergebnis end) desc nulls last,a.zehner desc nulls last,a.innenzehner desc nulls last) end as platz,
   count(*) filter (where a.vermerk is null) over(partition by a.turnier,a.disziplin,a.klasse) as teiln
  from anmeldungen a join turniere tu on tu.id=a.turnier join disziplinen d on d.nr=a.disziplin left join termine s on s.id=a.termin
  where a.ergebnis is not null or a.vermerk is not null) x
 where x.nutzer=auth.uid() order by x.datum $$;
create function vereinsranking(jahr int) returns table(nachname text,vorname text,wertungen bigint,gold bigint,silber bigint,bronze bigint)
language sql stable security definer set search_path=public as $$
 with eigen as (select lower(trim(verein)) v from anmeldungen where nutzer=auth.uid() and verein is not null order by id desc limit 1),
 e as (select a.nutzer,a.verein,coalesce(s.start,tu.frist) as datum,
   case when a.vermerk is null then rank() over(partition by a.turnier,a.disziplin,a.klasse
    order by (case when tu.wertung='niedrig' then -a.ergebnis else a.ergebnis end) desc nulls last,a.zehner desc nulls last,a.innenzehner desc nulls last) end as platz
  from anmeldungen a join turniere tu on tu.id=a.turnier left join termine s on s.id=a.termin
  where a.ergebnis is not null or a.vermerk is not null)
 select case when p.anonym and not wertet() and p.id<>auth.uid() then 'Anonym' else p.nachname end,
  case when p.anonym and not wertet() and p.id<>auth.uid() then '' else p.vorname end,
  count(*),count(*) filter(where e.platz=1),count(*) filter(where e.platz=2),count(*) filter(where e.platz=3)
 from e join profile p on p.id=e.nutzer join eigen on lower(trim(e.verein))=eigen.v
 where auth.uid() is not null and extract(year from e.datum at time zone 'Europe/Berlin')=jahr
 group by p.id,p.nachname,p.vorname,p.anonym order by 4 desc,5 desc,6 desc,3 desc limit 10 $$;
create function auslastung(t bigint) returns table(tag date,plaetze bigint,belegt bigint)
language sql stable security definer set search_path=public as $$
 select x.tag,sum(x.plaetze)::bigint,sum(x.belegt)::bigint from (
  select (s.start at time zone 'Europe/Berlin')::date as tag,s.plaetze,(select count(*) from anmeldungen a where a.termin=s.id) as belegt
  from termine s where s.turnier=t and wertet()) x group by x.tag order by x.tag $$;
create function anmeldeverlauf(t bigint) returns table(tag date,anzahl bigint)
language sql stable security definer set search_path=public as $$
 select (erstellt at time zone 'Europe/Berlin')::date,count(*) from anmeldungen where turnier=t and wertet() group by 1 order by 1 $$;
create function offene_ergebnisse(t bigint) returns table(gesamt bigint,bewertet bigint,termin_vorbei bigint)
language sql stable security definer set search_path=public as $$
 select count(*),count(*) filter(where ergebnis is not null or vermerk is not null),
  count(*) filter(where ergebnis is null and vermerk is null and termin in(select id from termine where start<now()))
 from anmeldungen where turnier=t and wertet() $$;
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;

-- Ergebnislisten: Verein, Klasse, 10er, Innenzehner, Vermerk
alter table anmeldungen add column verein text check(length(verein)<=100),
 add column klasse text check(klasse in('Jugendklasse','Damenklasse 1','Damenklasse 2','Schützenklasse','Altersklasse','Seniorenklasse','Superseniorenklasse')),
 add column zehner int check(zehner>=0), add column innenzehner int check(innenzehner>=0), add column vermerk text check(vermerk in('DQ','Abbruch'));
alter policy n on anmeldungen with check(nutzer=auth.uid() and termin is null and ergebnis is null and zehner is null and innenzehner is null and vermerk is null
 and offen(turnier) and exists(select 1 from turnier_disziplinen x where x.turnier=anmeldungen.turnier and x.disziplin=anmeldungen.disziplin));
drop function setze_ergebnis(bigint,numeric); drop function ergebnisse(bigint); drop function startliste(bigint);
create function setze_ergebnis(a bigint,p numeric,z int,i int,v text) returns void language plpgsql security definer set search_path=public as $$ begin
 if not wertet() or (rolle_ich()='schiessleiter' and exists(select 1 from anmeldungen where id=a and nutzer=auth.uid())) then raise 'Nicht erlaubt (eigene Ergebnisse trägt jemand anderes ein).'; end if;
 if v is not null and v not in('DQ','Abbruch') then raise 'Ungültiger Vermerk.'; end if;
 update anmeldungen set ergebnis=p, zehner=z, innenzehner=i, vermerk=v where id=a; end $$;
create function ergebnisse(t bigint) returns table(disziplin text,dname text,verband text,klasse text,nachname text,vorname text,verein text,punkte numeric,zehner int,innenzehner int,vermerk text,platz bigint)
language sql security definer set search_path=public as $$
 select a.disziplin,d.name,d.verband,coalesce(a.klasse,'Ohne Klasse'),
  case when p.anonym and not wertet() and p.id<>auth.uid() then 'Anonym' else p.nachname end,
  case when p.anonym and not wertet() and p.id<>auth.uid() then '' else p.vorname end,
  case when p.anonym and not wertet() and p.id<>auth.uid() then '' else a.verein end,
  a.ergebnis,a.zehner,a.innenzehner,a.vermerk,
  case when a.vermerk is null then rank() over(partition by a.disziplin,a.klasse,(a.vermerk is null) order by a.ergebnis desc nulls last,a.zehner desc nulls last,a.innenzehner desc nulls last) end
 from anmeldungen a join profile p on p.id=a.nutzer join disziplinen d on d.nr=a.disziplin
 where a.turnier=t and (a.ergebnis is not null or a.vermerk is not null) and auth.uid() is not null
 order by 1,4,12 nulls last,5 $$;
create function turniere_mit_ergebnissen() returns table(turnier bigint) language sql security definer set search_path=public as $$
 select distinct a.turnier from anmeldungen a where (a.ergebnis is not null or a.vermerk is not null) and auth.uid() is not null $$;
create function startliste(t bigint) returns table(id bigint,nachname text,vorname text,disziplin text,klasse text,waffe text,kaliber text,start timestamptz,ergebnis numeric,zehner int,innenzehner int,vermerk text)
language sql security definer set search_path=public as $$
 select a.id,p.nachname,p.vorname,a.disziplin,a.klasse,a.waffe,a.kaliber,s.start,a.ergebnis,a.zehner,a.innenzehner,a.vermerk from anmeldungen a
 join profile p on p.id=a.nutzer left join termine s on s.id=a.termin
 where a.turnier=t and wertet() order by s.start nulls last,p.nachname $$;
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;

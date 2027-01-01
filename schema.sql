-- In einem NEUEN Supabase-Projekt im SQL Editor ausführen
create table profile(id uuid primary key references auth.users on delete cascade, email text not null,
 vorname text not null check(length(vorname)<=60), nachname text not null check(length(nachname)<=60),
 rolle text not null default 'teilnehmer' check(rolle in('admin','vorstand','teilnehmer')));
create table turniere(id bigint generated always as identity primary key, titel text not null check(length(titel) between 1 and 100), frist timestamptz not null);
create table disziplinen(nr text primary key, name text not null);
insert into disziplinen values('4301','25m Speed Flinte, Selbstlade, offen'),('4302','25m Speed Flinte, Selbstlade, optisch'),
('4303','25m Speed Flinte, Repetier, offen'),('4304','25m Speed Flinte, Repetier, optisch');
create table termine(id bigint generated always as identity primary key, turnier bigint not null references turniere on delete cascade,
 start timestamptz not null, plaetze int not null check(plaetze>0), unique(turnier,start));
create table anmeldungen(id bigint generated always as identity primary key,
 turnier bigint not null references turniere on delete cascade,
 nutzer uuid not null default auth.uid() references profile on delete cascade,
 disziplin text not null references disziplinen, waffe text not null check(length(waffe) between 1 and 80),
 kaliber text not null check(length(kaliber) between 1 and 40),
 termin bigint references termine on delete set null, unique(turnier,nutzer,disziplin));

create function neuer_nutzer() returns trigger language plpgsql security definer set search_path=public as $$ begin
 insert into profile(id,email,vorname,nachname) values(new.id,new.email,
 left(coalesce(new.raw_user_meta_data->>'vorname',''),60),left(coalesce(new.raw_user_meta_data->>'nachname',''),60));
 return new; end $$;
create trigger neu after insert on auth.users for each row execute function neuer_nutzer();
create function rolle_ich() returns text language sql stable security definer set search_path=public as $$ select rolle from profile where id=auth.uid() $$;
create function leitung() returns boolean language sql stable as $$ select coalesce(public.rolle_ich() in('admin','vorstand'),false) $$;
create function offen(t bigint) returns boolean language sql stable security definer set search_path=public as $$ select exists(select 1 from turniere where id=t and frist>now()) $$;

alter table profile enable row level security; alter table turniere enable row level security;
alter table disziplinen enable row level security; alter table termine enable row level security;
alter table anmeldungen enable row level security;
create policy l on profile for select to authenticated using(id=auth.uid() or leitung());
create policy l on turniere for select to authenticated using(true);
create policy v on turniere for all to authenticated using(leitung());
create policy l on disziplinen for select to authenticated using(true);
create policy v on disziplinen for all to authenticated using(leitung());
create policy l on termine for select to authenticated using(true);
create policy v on termine for all to authenticated using(leitung());
create policy l on anmeldungen for select to authenticated using(nutzer=auth.uid() or leitung());
create policy n on anmeldungen for insert to authenticated with check(nutzer=auth.uid() and termin is null and offen(turnier));
create policy d on anmeldungen for delete to authenticated using(leitung() or (nutzer=auth.uid() and offen(turnier)));
revoke update on profile, anmeldungen from anon, authenticated;

create function setze_rolle(u uuid,r text) returns void language plpgsql security definer set search_path=public as $$ begin
 if rolle_ich() is distinct from 'admin' or u=auth.uid() then raise 'Nicht erlaubt (nur Admins, nicht für sich selbst).'; end if;
 update profile set rolle=r where id=u; end $$;
create function freie_termine(t bigint) returns table(id bigint,start timestamptz,frei bigint)
language sql security definer set search_path=public as $$
 select s.id,s.start,s.plaetze-count(a.id) from termine s left join anmeldungen a on a.termin=s.id
 where s.turnier=t and s.start>now() and auth.uid() is not null group by s.id order by s.start $$;
create function buchen(a bigint,s bigint) returns void language plpgsql security definer set search_path=public as $$
declare t bigint; p int; begin
 select turnier into t from anmeldungen where id=a and nutzer=auth.uid();
 if t is null or offen(t) then raise 'Buchung noch nicht möglich.'; end if;
 select plaetze into p from termine where id=s and turnier=t and start>now() for update;
 if p is null or (select count(*) from anmeldungen where termin=s and id<>a)>=p then raise 'Termin ist nicht mehr frei.'; end if;
 update anmeldungen set termin=s where id=a; end $$;
create function termine_erzeugen(t bigint,von date,bis date,tage int[],ab time,ende time,minuten int,anzahl int) returns void
language plpgsql set search_path=public as $$ begin
 if not leitung() or minuten<10 or bis-von>366 then raise 'Nicht erlaubt oder ungültig.'; end if;
 insert into termine(turnier,start,plaetze) select t,x at time zone 'Europe/Berlin',anzahl
 from generate_series(von::timestamp,bis::timestamp,'1 day') d,
 generate_series(d+ab,d+ende-make_interval(mins=>minuten),make_interval(mins=>minuten)) x
 where extract(isodow from d)::int=any(tage) on conflict do nothing; end $$;
alter table anmeldungen add column ergebnis numeric check(ergebnis>=0);
alter policy n on anmeldungen with check(nutzer=auth.uid() and termin is null and ergebnis is null and offen(turnier));
create function setze_ergebnis(a bigint,p numeric) returns void language plpgsql security definer set search_path=public as $$ begin
 if not leitung() then raise 'Nicht erlaubt.'; end if;
 update anmeldungen set ergebnis=p where id=a; end $$;
create function ergebnisse(t bigint) returns table(disziplin text,nachname text,vorname text,punkte numeric,platz bigint)
language sql security definer set search_path=public as $$
 select a.disziplin,p.nachname,p.vorname,a.ergebnis,rank() over(partition by a.disziplin order by a.ergebnis desc)
 from anmeldungen a join profile p on p.id=a.nutzer
 where a.turnier=t and a.ergebnis is not null and auth.uid() is not null order by 1,5 $$;
create function statistik(t bigint) returns table(disziplin text,starts bigint,gebucht bigint,gewertet bigint)
language sql security definer set search_path=public as $$
 select disziplin,count(*),count(termin),count(ergebnis) from anmeldungen where turnier=t and auth.uid() is not null group by 1 order by 2 desc $$;
-- Zugriffsfreigaben (Zeilenschutz oben bleibt wirksam)
grant usage on schema public to anon, authenticated;
revoke all on all tables in schema public from anon, authenticated;
grant select on profile to authenticated;
grant select,insert,update,delete on turniere,disziplinen,termine to authenticated;
grant select,insert,delete on anmeldungen to authenticated;
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
-- Rolle Schießleiter
alter table profile drop constraint profile_rolle_check;
alter table profile add constraint profile_rolle_check check(rolle in('admin','vorstand','schiessleiter','teilnehmer'));
create function wertet() returns boolean language sql stable as $$ select coalesce(public.rolle_ich() in('admin','vorstand','schiessleiter'),false) $$;
create or replace function setze_ergebnis(a bigint,p numeric) returns void language plpgsql security definer set search_path=public as $$ begin
 if not wertet() or (rolle_ich()='schiessleiter' and exists(select 1 from anmeldungen where id=a and nutzer=auth.uid())) then raise 'Nicht erlaubt (eigene Ergebnisse trägt jemand anderes ein).'; end if;
 update anmeldungen set ergebnis=p where id=a; end $$;
create function startliste(t bigint) returns table(id bigint,nachname text,vorname text,disziplin text,waffe text,kaliber text,start timestamptz,ergebnis numeric)
language sql security definer set search_path=public as $$
 select a.id,p.nachname,p.vorname,a.disziplin,a.waffe,a.kaliber,s.start,a.ergebnis from anmeldungen a
 join profile p on p.id=a.nutzer left join termine s on s.id=a.termin
 where a.turnier=t and wertet() order by s.start nulls last,p.nachname $$;
revoke execute on function wertet(), startliste(bigint) from public, anon;
grant execute on function wertet(), startliste(bigint) to authenticated;
-- Datenschutz: Name in Ranglisten verbergen, Konto selbst löschen
alter table profile add column anonym boolean not null default false;
create function setze_anonym(wert boolean) returns void language sql security definer set search_path=public as $$
 update profile set anonym=wert where id=auth.uid() $$;
create or replace function ergebnisse(t bigint) returns table(disziplin text,nachname text,vorname text,punkte numeric,platz bigint)
language sql security definer set search_path=public as $$
 select a.disziplin, case when p.anonym and not wertet() and p.id<>auth.uid() then 'Anonym' else p.nachname end,
 case when p.anonym and not wertet() and p.id<>auth.uid() then '' else p.vorname end,
 a.ergebnis, rank() over(partition by a.disziplin order by a.ergebnis desc)
 from anmeldungen a join profile p on p.id=a.nutzer
 where a.turnier=t and a.ergebnis is not null and auth.uid() is not null order by 1,5 $$;
create function loesche_mein_konto() returns void language plpgsql security definer set search_path=public as $$ begin
 if auth.uid() is null then raise 'Nicht angemeldet.'; end if;
 if rolle_ich()='admin' and (select count(*) from profile where rolle='admin')<2 then raise 'Zuerst einen zweiten Admin ernennen.'; end if;
 delete from auth.users where id=auth.uid(); end $$;
revoke execute on function setze_anonym(boolean), loesche_mein_konto() from public, anon;
grant execute on function setze_anonym(boolean), loesche_mein_konto() to authenticated;
alter table disziplinen add column verband text not null default 'Individuell' check(verband in('BDS','DSB','Individuell'));
create table turnier_disziplinen(turnier bigint references turniere on delete cascade, disziplin text references disziplinen on delete cascade, primary key(turnier,disziplin));
alter table turnier_disziplinen enable row level security;
create policy l on turnier_disziplinen for select to authenticated using(true);
create policy v on turnier_disziplinen for all to authenticated using(leitung());
revoke all on turnier_disziplinen from anon, authenticated;
grant select,insert,delete on turnier_disziplinen to authenticated;
alter policy n on anmeldungen with check(nutzer=auth.uid() and termin is null and ergebnis is null and offen(turnier)
 and exists(select 1 from turnier_disziplinen x where x.turnier=anmeldungen.turnier and x.disziplin=anmeldungen.disziplin));
-- geprüfter Grundbestand aus der BDS-Kennziffernliste (nicht vollständig)
insert into disziplinen(nr,name,verband)
select (p+n)::text, art||' '||titel,'BDS' from (values(1000,'25m Präzision'),(1100,'25m Kombi')) a(p,art), (values
(1,'Pistole bis 9 mm'),(2,'Pistole über 9 mm'),(3,'Pistole Magnum bis .357'),(4,'Pistole Magnum über .357'),(6,'Revolver bis .38'),(7,'Revolver über .38'),
(8,'Revolver Magnum bis .357'),(9,'Revolver Magnum über .357'),(10,'Freie Klasse .22 offen'),(11,'Freie Klasse ab .30'),(12,'Freie Klasse .22 Optik'),(14,'Dienst-Sportpistole/-revolver'),(15,'Freie Klasse .32 S&W long')) b(n,titel)
on conflict(nr) do update set name=excluded.name, verband='BDS';
update disziplinen set verband='BDS' where nr in('4301','4302','4303','4304');
delete from turnier_disziplinen where disziplin in(select nr from disziplinen where verband='DSB');
delete from disziplinen d where verband='DSB' and not exists(select 1 from anmeldungen a where a.disziplin=d.nr);
update disziplinen set verband='Individuell' where verband='DSB'; -- nur noch von alten Starts benutzt
alter table disziplinen drop constraint disziplinen_verband_check;
alter table disziplinen add constraint disziplinen_verband_check check(verband in('BDS','Individuell'));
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
-- Verband- und vereinsneutral, frei gestaltbare Veranstaltungen, DSB wieder zulassen
create table einstellungen(id int primary key default 1 check(id=1), verein text not null default '' check(length(verein)<=100), landesverband text not null default '' check(length(landesverband)<=100));
insert into einstellungen values(1,'','');
alter table einstellungen enable row level security;
create policy l on einstellungen for select to anon, authenticated using(true);
create policy a on einstellungen for update to authenticated using(rolle_ich()='admin') with check(rolle_ich()='admin');
revoke all on einstellungen from anon, authenticated;
grant select on einstellungen to anon, authenticated; grant update on einstellungen to authenticated;

alter table turniere add column typ text not null default 'offiziell' check(typ in('offiziell','intern')),
 add column beschreibung text check(length(beschreibung)<=500), add column ort text check(length(ort)<=100),
 add column wertung text not null default 'hoch' check(wertung in('hoch','niedrig')),
 add column einheit text not null default 'Punkte' check(length(einheit) between 1 and 20),
 add column waffe_pflicht boolean not null default true,
 add column klassen text[] check(coalesce(array_length(klassen,1),0)<=12);
alter table anmeldungen drop constraint anmeldungen_klasse_check;
alter table anmeldungen add constraint anmeldungen_klasse_check check(length(klasse)<=40);
alter table disziplinen drop constraint disziplinen_verband_check;
alter table disziplinen add constraint disziplinen_verband_check check(verband in('BDS','DSB','Individuell'));

create or replace function ergebnisse(t bigint) returns table(disziplin text,dname text,verband text,klasse text,nachname text,vorname text,verein text,punkte numeric,zehner int,innenzehner int,vermerk text,platz bigint)
language sql security definer set search_path=public as $$
 select a.disziplin,d.name,d.verband,coalesce(a.klasse,'Ohne Klasse'),
  case when p.anonym and not wertet() and p.id<>auth.uid() then 'Anonym' else p.nachname end,
  case when p.anonym and not wertet() and p.id<>auth.uid() then '' else p.vorname end,
  case when p.anonym and not wertet() and p.id<>auth.uid() then '' else a.verein end,
  a.ergebnis,a.zehner,a.innenzehner,a.vermerk,
  case when a.vermerk is null then rank() over(partition by a.disziplin,a.klasse,(a.vermerk is null)
   order by (case when tu.wertung='niedrig' then -a.ergebnis else a.ergebnis end) desc nulls last,a.zehner desc nulls last,a.innenzehner desc nulls last) end
 from anmeldungen a join profile p on p.id=a.nutzer join disziplinen d on d.nr=a.disziplin join turniere tu on tu.id=a.turnier
 where a.turnier=t and (a.ergebnis is not null or a.vermerk is not null) and auth.uid() is not null
 order by 1,4,12 nulls last,5 $$;
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
-- Dashboard-Widgets
alter table profile add column widgets jsonb check(widgets is null or (jsonb_typeof(widgets)='array' and jsonb_array_length(widgets)<=20));
create function setze_widgets(w jsonb) returns void language sql security definer set search_path=public as $$
 update profile set widgets=w where id=auth.uid() $$;
create function meine_ergebnisse() returns table(turnier bigint,titel text,datum timestamptz,disziplin text,dname text,verband text,klasse text,punkte numeric,vermerk text,platz bigint,teilnehmer bigint)
language sql stable security definer set search_path=public as $$
 select x.turnier,x.titel,x.datum,x.disziplin,x.dname,x.verband,x.klasse,x.punkte,x.vermerk,x.platz,x.teiln from (
  select a.turnier,tu.titel,coalesce(s.start,tu.frist) as datum,a.disziplin,d.name as dname,d.verband,coalesce(a.klasse,'Ohne Klasse') as klasse,a.ergebnis as punkte,a.vermerk,a.nutzer,
   case when a.vermerk is null then rank() over(partition by a.turnier,a.disziplin,a.klasse,(a.vermerk is null)
    order by (case when tu.wertung='niedrig' then -a.ergebnis else a.ergebnis end) desc nulls last,a.zehner desc nulls last,a.innenzehner desc nulls last) end as platz,
   count(*) filter (where a.vermerk is null) over(partition by a.turnier,a.disziplin,a.klasse) as teiln
  from anmeldungen a join turniere tu on tu.id=a.turnier join disziplinen d on d.nr=a.disziplin left join termine s on s.id=a.termin
  where a.ergebnis is not null or a.vermerk is not null) x
 where x.nutzer=auth.uid() order by x.datum $$;
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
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
-- Zeitfenster: jeder Wochentag mit eigenen Uhrzeiten
create or replace function termine_plan_erzeugen(t bigint,von date,bis date,plan jsonb,minuten int,anzahl int) returns int
language plpgsql set search_path=public as $$
declare n int;
begin
 if not leitung() then raise 'Nicht erlaubt.'; end if;
 if minuten is null or minuten<10 or minuten>480 or anzahl is null or anzahl<1 or anzahl>500 or von is null or bis is null or bis<von or bis-von>366 then raise 'Ungültige Werte (Zeitraum, Dauer oder Plätze).'; end if;
 if jsonb_typeof(plan)<>'array' or jsonb_array_length(plan)=0 or jsonb_array_length(plan)>14 then raise 'Bitte mindestens einen Wochentag wählen.'; end if;
 if exists(select 1 from jsonb_to_recordset(plan) as p(tag int,ab time,ende time) where p.tag is null or p.tag not between 1 and 7 or p.ab is null or p.ende is null or p.ende<=p.ab) then raise 'Ungültiger Wochentag oder Zeitraum: Das Ende muss nach dem Beginn liegen.'; end if;
 select count(*) into n from generate_series(von::timestamp,bis::timestamp,'1 day') d
  join jsonb_to_recordset(plan) as p(tag int,ab time,ende time) on extract(isodow from d)::int=p.tag
  cross join lateral generate_series(d+p.ab,d+p.ende-make_interval(mins=>minuten),make_interval(mins=>minuten)) x;
 if n>3000 then raise 'Zu viele Zeitfenster (% geplant, höchstens 3000).',n; end if;
 insert into termine(turnier,start,plaetze)
  select t,x at time zone 'Europe/Berlin',anzahl from generate_series(von::timestamp,bis::timestamp,'1 day') d
  join jsonb_to_recordset(plan) as p(tag int,ab time,ende time) on extract(isodow from d)::int=p.tag
  cross join lateral generate_series(d+p.ab,d+p.ende-make_interval(mins=>minuten),make_interval(mins=>minuten)) x
  on conflict do nothing;
 get diagnostics n=row_count;
 return n;
end $$;
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
-- Benutzerdaten ändern
create or replace function setze_name(v text,n text) returns void language plpgsql security definer set search_path=public as $$
begin
 v:=trim(v); n:=trim(n);
 if auth.uid() is null then raise 'Nicht angemeldet.'; end if;
 if length(v) not between 1 and 60 or length(n) not between 1 and 60 then raise 'Vor- und Nachname müssen 1 bis 60 Zeichen lang sein.'; end if;
 update profile set vorname=v,nachname=n where id=auth.uid();
end $$;
create or replace function admin_setze_name(u uuid,v text,n text) returns void language plpgsql security definer set search_path=public as $$
begin
 v:=trim(v); n:=trim(n);
 if rolle_ich() is distinct from 'admin' then raise 'Nur für Admins.'; end if;
 if length(v) not between 1 and 60 or length(n) not between 1 and 60 then raise 'Vor- und Nachname müssen 1 bis 60 Zeichen lang sein.'; end if;
 update profile set vorname=v,nachname=n where id=u;
end $$;
create or replace function profil_email_sync() returns trigger language plpgsql security definer set search_path=public as $$
begin update profile set email=new.email where id=new.id; return new; end $$;
drop trigger if exists email_sync on auth.users;
create trigger email_sync after update of email on auth.users for each row when (old.email is distinct from new.email) execute function profil_email_sync();
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;

-- Status-E-Mails bei Benutzeranlage, -änderung und -löschung (Entwicklungsphase)
create extension if not exists pg_net with schema extensions;

-- Zugangsdaten der Funktion (nur für die Datenbank selbst lesbar, nicht über die App)
create table if not exists intern_einstellungen(id int primary key default 1 check(id=1), url text, secret text, aktiv boolean not null default true);
insert into intern_einstellungen(id) values(1) on conflict do nothing;
alter table intern_einstellungen enable row level security;
revoke all on intern_einstellungen from anon, authenticated;

-- Passwort- und Bestätigungsereignisse aus der Anmeldung ins Profil spiegeln (ohne Passwortdaten)
alter table profile add column if not exists passwort_geaendert timestamptz, add column if not exists email_bestaetigt timestamptz;
create or replace function auth_ereignisse_sync() returns trigger language plpgsql security definer set search_path=public as $$
begin
 if new.encrypted_password is distinct from old.encrypted_password then update profile set passwort_geaendert=now() where id=new.id; end if;
 if old.email_confirmed_at is null and new.email_confirmed_at is not null then update profile set email_bestaetigt=new.email_confirmed_at where id=new.id; end if;
 return new;
end $$;
drop trigger if exists auth_sync on auth.users;
create trigger auth_sync after update of encrypted_password,email_confirmed_at on auth.users for each row execute function auth_ereignisse_sync();

-- Meldung an die Funktion "status-mail". Fehler dürfen nie eine Registrierung oder Änderung blockieren.
create or replace function status_mail_senden() returns trigger language plpgsql security definer set search_path=public,extensions as $$
declare e record; payload jsonb;
begin
 begin
  select url,secret,aktiv into e from intern_einstellungen where id=1;
  if e.aktiv and e.url is not null and e.secret is not null then
   if tg_op='INSERT' then payload:=jsonb_build_object('art','INSERT','record',to_jsonb(new));
   elsif tg_op='UPDATE' then
    if (to_jsonb(new)-'widgets')=(to_jsonb(old)-'widgets') then return new; end if; -- Widget-Auswahl ist keine Benutzeränderung
    payload:=jsonb_build_object('art','UPDATE','record',to_jsonb(new),'old_record',to_jsonb(old));
   else payload:=jsonb_build_object('art','DELETE','old_record',to_jsonb(old)); end if;
   perform net.http_post(url:=e.url,body:=payload,headers:=jsonb_build_object('Content-Type','application/json','x-webhook-secret',e.secret),timeout_milliseconds:=5000);
  end if;
 exception when others then null;
 end;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;
drop trigger if exists status_mail on profile;
create trigger status_mail after insert or update or delete on profile for each row execute function status_mail_senden();

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;

-- Update 21: Teilnehmer ohne Konto, Rollen-Anfragen, Nachrichten
-- Voraussetzung: 1-update-status-mail.sql wurde ausgeführt.

-- 1) Teilnehmer ohne Konto (ohne E-Mail-Adresse, kein Login)
alter table profile drop constraint if exists profile_id_fkey;
alter table profile alter column id set default gen_random_uuid();
alter table profile alter column email drop not null;
alter table profile add column if not exists konto boolean not null default true;
create or replace function profil_loeschen() returns trigger language plpgsql security definer set search_path=public as $$
begin delete from profile where id=old.id; return old; end $$;
drop trigger if exists auth_geloescht on auth.users;
create trigger auth_geloescht after delete on auth.users for each row execute function profil_loeschen();

-- 2) Registrierung auf der Startseite erzeugt IMMER einen Teilnehmer (Metadaten des Aufrufers werden nur für den Namen gelesen)
create or replace function neuer_nutzer() returns trigger language plpgsql security definer set search_path=public as $$
begin
 insert into profile(id,email,vorname,nachname,rolle,konto)
 values(new.id,new.email,left(coalesce(new.raw_user_meta_data->>'vorname',''),60),left(coalesce(new.raw_user_meta_data->>'nachname',''),60),'teilnehmer',true);
 return new;
end $$;

-- 3) Nachrichten und Rollen-Anfragen
create table if not exists nachrichten(id bigint generated always as identity primary key, nutzer uuid not null references profile on delete cascade,
 titel text not null check(length(titel)<=120), text text not null check(length(text)<=600), erstellt timestamptz not null default now(), gelesen boolean not null default false);
create table if not exists rollenanfragen(id bigint generated always as identity primary key, nutzer uuid not null references profile on delete cascade,
 gewuenscht text not null check(gewuenscht in('schiessleiter','vorstand','admin')), grund text check(length(grund)<=300),
 status text not null default 'offen' check(status in('offen','genehmigt','abgelehnt')), erstellt timestamptz not null default now(),
 bearbeitet timestamptz, bearbeitet_von uuid references profile on delete set null, kommentar text check(length(kommentar)<=300));
create unique index if not exists rollenanfrage_eine_offene on rollenanfragen(nutzer) where status='offen';
alter table nachrichten enable row level security; alter table rollenanfragen enable row level security;
drop policy if exists eigene on nachrichten; create policy eigene on nachrichten for select to authenticated using(nutzer=auth.uid());
drop policy if exists sicht on rollenanfragen; create policy sicht on rollenanfragen for select to authenticated using(nutzer=auth.uid() or rolle_ich()='admin');
revoke all on nachrichten, rollenanfragen from anon, authenticated;
grant select on nachrichten, rollenanfragen to authenticated;

create or replace function nachricht_gelesen(n bigint default null) returns void language sql security definer set search_path=public as $$
 update nachrichten set gelesen=true where nutzer=auth.uid() and (n is null or id=n) $$;

create or replace function rolle_anfragen(r text,g text) returns void language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is null then raise 'Nicht angemeldet.'; end if;
 if rolle_ich() is distinct from 'teilnehmer' then raise 'Nur Teilnehmer können eine höhere Rolle anfragen.'; end if;
 if r not in('schiessleiter','vorstand','admin') then raise 'Ungültige Rolle.'; end if;
 insert into rollenanfragen(nutzer,gewuenscht,grund) values(auth.uid(),r,left(nullif(trim(g),''),300));
 insert into nachrichten(nutzer,titel,text) values(auth.uid(),'Anfrage eingegangen','Deine Anfrage für eine höhere Rolle wurde an die Admins gesendet. Hier erfährst du das Ergebnis.');
exception when unique_violation then raise 'Du hast bereits eine offene Anfrage.';
end $$;

create or replace function anfrage_bearbeiten(a bigint,entscheidung text,k text) returns void language plpgsql security definer set search_path=public as $$
declare x rollenanfragen; namen jsonb:='{"schiessleiter":"Schießleiter","vorstand":"Vorstand","admin":"Admin"}';
begin
 if rolle_ich() is distinct from 'admin' then raise 'Nur für Admins.'; end if;
 if entscheidung not in('genehmigt','abgelehnt') then raise 'Ungültige Entscheidung.'; end if;
 select * into x from rollenanfragen where id=a and status='offen' for update;
 if not found then raise 'Anfrage nicht gefunden oder bereits bearbeitet.'; end if;
 if entscheidung='genehmigt' then
  perform set_config('app.anfrage','1',true);
  update profile set rolle=x.gewuenscht where id=x.nutzer and konto;
 else
  insert into nachrichten(nutzer,titel,text) values(x.nutzer,'Anfrage abgelehnt','Deine Anfrage für die Rolle „'||(namen->>x.gewuenscht)||'“ wurde abgelehnt.'||coalesce(' Hinweis: '||nullif(trim(k),''),''));
 end if;
 update rollenanfragen set status=entscheidung,bearbeitet=now(),bearbeitet_von=auth.uid(),kommentar=left(nullif(trim(k),''),300) where id=a;
end $$;

-- Rollenwechsel melden: Nachricht an den Benutzer (Infobox im Dashboard)
create or replace function rolle_nachricht() returns trigger language plpgsql security definer set search_path=public as $$
declare namen jsonb:='{"teilnehmer":"Teilnehmer","schiessleiter":"Schießleiter","vorstand":"Vorstand","admin":"Admin"}';
begin
 if new.konto and old.rolle is distinct from new.rolle then
  insert into nachrichten(nutzer,titel,text) values(new.id,'Deine Rolle wurde geändert',
   case when current_setting('app.anfrage',true)='1' then 'Deine Anfrage wurde genehmigt. Du hast jetzt die Rolle „'||(namen->>new.rolle)||'“.'
        else 'Ein Admin hat deine Rolle geändert. Du hast jetzt die Rolle „'||(namen->>new.rolle)||'“.' end
   ||' Lade die Seite neu, damit alle Funktionen erscheinen.');
 end if;
 return new;
end $$;
drop trigger if exists rolle_info on profile;
create trigger rolle_info after update of rolle on profile for each row execute function rolle_nachricht();

-- E-Mail an die Admins bei neuer Anfrage (Fehler blockieren nie)
create or replace function anfrage_mail_senden() returns trigger language plpgsql security definer set search_path=public,extensions as $$
declare e record;
begin
 begin
  select url,secret,aktiv into e from intern_einstellungen where id=1;
  if e.aktiv and e.url is not null and e.secret is not null then
   perform net.http_post(url:=e.url,
    body:=jsonb_build_object('art','ANFRAGE','anfrage',to_jsonb(new),'benutzer',(select to_jsonb(p)-'widgets' from profile p where p.id=new.nutzer),
     'empfaenger',(select coalesce(jsonb_agg(email),'[]'::jsonb) from profile where rolle='admin' and konto and email is not null)),
    headers:=jsonb_build_object('Content-Type','application/json','x-webhook-secret',e.secret),timeout_milliseconds:=5000);
  end if;
 exception when others then null;
 end;
 return new;
end $$;
drop trigger if exists anfrage_mail on rollenanfragen;
create trigger anfrage_mail after insert on rollenanfragen for each row execute function anfrage_mail_senden();

-- Status-Mail: keine Meldungen für Teilnehmer ohne Konto
create or replace function status_mail_senden() returns trigger language plpgsql security definer set search_path=public,extensions as $$
declare e record; payload jsonb;
begin
 if tg_op='DELETE' then if old.konto is false then return old; end if; elsif new.konto is false then return new; end if;
 begin
  select url,secret,aktiv into e from intern_einstellungen where id=1;
  if e.aktiv and e.url is not null and e.secret is not null then
   if tg_op='INSERT' then payload:=jsonb_build_object('art','INSERT','record',to_jsonb(new));
   elsif tg_op='UPDATE' then
    if (to_jsonb(new)-'widgets')=(to_jsonb(old)-'widgets') then return new; end if;
    payload:=jsonb_build_object('art','UPDATE','record',to_jsonb(new),'old_record',to_jsonb(old));
   else payload:=jsonb_build_object('art','DELETE','old_record',to_jsonb(old)); end if;
   perform net.http_post(url:=e.url,body:=payload,headers:=jsonb_build_object('Content-Type','application/json','x-webhook-secret',e.secret),timeout_milliseconds:=5000);
  end if;
 exception when others then null;
 end;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;

-- 4) Teilnehmer ohne Konto verwalten (Admin und Vorstand)
create or replace function gast_anlegen(v text,n text) returns uuid language plpgsql security definer set search_path=public as $$
declare g uuid;
begin
 if rolle_ich() not in('admin','vorstand') then raise 'Nicht erlaubt.'; end if;
 v:=trim(v); n:=trim(n);
 if length(v) not between 1 and 60 or length(n) not between 1 and 60 then raise 'Vor- und Nachname müssen 1 bis 60 Zeichen lang sein.'; end if;
 insert into profile(vorname,nachname,konto) values(v,n,false) returning id into g;
 return g;
end $$;
create or replace function gast_anmelden(g uuid,t bigint,d text,kl text,ve text,w text,k text) returns void language plpgsql security definer set search_path=public as $$
begin
 if rolle_ich() not in('admin','vorstand') then raise 'Nicht erlaubt.'; end if;
 if not exists(select 1 from profile where id=g and konto=false) then raise 'Nur für Teilnehmer ohne Konto.'; end if;
 if not exists(select 1 from turnier_disziplinen where turnier=t and disziplin=d) then raise 'Disziplin ist für diesen Wettkampf nicht freigegeben.'; end if;
 insert into anmeldungen(turnier,nutzer,disziplin,waffe,kaliber,klasse,verein) values(t,g,d,left(coalesce(nullif(trim(w),''),'–'),80),left(coalesce(nullif(trim(k),''),'–'),40),left(nullif(trim(kl),''),40),left(nullif(trim(ve),''),100));
exception when unique_violation then raise 'Dieser Start existiert bereits.';
end $$;
create or replace function gast_loeschen(g uuid) returns void language plpgsql security definer set search_path=public as $$
begin
 if rolle_ich() is distinct from 'admin' then raise 'Nur für Admins.'; end if;
 delete from profile where id=g and konto=false;
end $$;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;

-- Update 22: mehrere Rollen je Benutzer (eine aktive Rolle) und gespeicherte Waffen
-- Voraussetzung: 1-update-status-mail.sql und 2-update-konten-rollen.sql wurden ausgeführt.

-- 1) Rollen: "rollen" = alle zugewiesenen Rollen, "rolle" = die aktive Rolle (nur eine, wie bei AWS, Snowflake oder dem Drupal Role Switcher)
alter table profile add column if not exists rollen text[] not null default '{teilnehmer}';
update profile set rollen=array_append(rollen,rolle) where not (rolle=any(rollen));   -- bisherige Rolle übernehmen, Teilnehmer bleibt zusätzlich erhalten
alter table profile drop constraint if exists profile_rollen_check;
alter table profile add constraint profile_rollen_check check(cardinality(rollen)>=1 and rollen <@ array['teilnehmer','schiessleiter','vorstand','admin'] and rolle=any(rollen));

-- Aktive Rolle wechseln: nur auf eine zugewiesene Rolle, die Rechte werden NICHT addiert (geringste Rechte)
create or replace function rolle_wechseln(r text) returns void language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is null then raise 'Nicht angemeldet.'; end if;
 update profile set rolle=r where id=auth.uid() and konto and r=any(rollen);
 if not found then raise 'Diese Rolle ist dir nicht zugewiesen.'; end if;
end $$;

-- Rollen eines Benutzers festlegen (nur aktive Rolle Admin, nicht für das eigene Konto)
create or replace function setze_rollen(u uuid,r text[]) returns void language plpgsql security definer set search_path=public as $$
declare neu text[]; alt text[]; aktiv text;
begin
 if rolle_ich() is distinct from 'admin' or u=auth.uid() then raise 'Nur Admins mit aktiver Rolle Admin, und nicht für das eigene Konto.'; end if;
 select coalesce(array_agg(x order by array_position(array['admin','vorstand','schiessleiter','teilnehmer'],x)),'{}') into neu
  from (select distinct x from unnest(r) x where x in('teilnehmer','schiessleiter','vorstand','admin')) s;
 if cardinality(neu)<1 then raise 'Mindestens eine Rolle wählen.'; end if;
 select rollen,rolle into alt,aktiv from profile where id=u and konto for update;
 if not found then raise 'Benutzer nicht gefunden oder ohne Konto.'; end if;
 if 'admin'=any(alt) and not ('admin'=any(neu)) and (select count(*) from profile where 'admin'=any(rollen) and konto and id<>u)<1 then raise 'Es muss mindestens ein Admin bleiben.'; end if;
 if not (aktiv=any(neu)) then aktiv:=neu[1]; end if;   -- höchste verbleibende Rolle wird aktiv
 update profile set rollen=neu,rolle=aktiv where id=u;
end $$;

-- Kompatibilität für die Funktion "benutzer" (Einladung): gewählte Rolle plus Teilnehmer, gewählte Rolle aktiv
create or replace function setze_rolle(u uuid,r text) returns void language plpgsql security definer set search_path=public as $$
begin
 perform setze_rollen(u,array[r,'teilnehmer']);
 update profile set rolle=r where id=u and r=any(rollen);
end $$;

-- Rollenanfrage: neue Rolle wird ZUSÄTZLICH vergeben und aktiv geschaltet
create or replace function anfrage_bearbeiten(a bigint,entscheidung text,k text) returns void language plpgsql security definer set search_path=public as $$
declare x rollenanfragen; namen jsonb:='{"schiessleiter":"Schießleiter","vorstand":"Vorstand","admin":"Admin"}';
begin
 if rolle_ich() is distinct from 'admin' then raise 'Nur für Admins.'; end if;
 if entscheidung not in('genehmigt','abgelehnt') then raise 'Ungültige Entscheidung.'; end if;
 select * into x from rollenanfragen where id=a and status='offen' for update;
 if not found then raise 'Anfrage nicht gefunden oder bereits bearbeitet.'; end if;
 if entscheidung='genehmigt' then
  perform set_config('app.anfrage','1',true);
  update profile set rollen=case when x.gewuenscht=any(rollen) then rollen else array_append(rollen,x.gewuenscht) end, rolle=x.gewuenscht where id=x.nutzer and konto;
 else
  insert into nachrichten(nutzer,titel,text) values(x.nutzer,'Anfrage abgelehnt','Deine Anfrage für die Rolle „'||(namen->>x.gewuenscht)||'“ wurde abgelehnt.'||coalesce(' Hinweis: '||nullif(trim(k),''),''));
 end if;
 update rollenanfragen set status=entscheidung,bearbeitet=now(),bearbeitet_von=auth.uid(),kommentar=left(nullif(trim(k),''),300) where id=a;
end $$;
create or replace function rolle_anfragen(r text,g text) returns void language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is null then raise 'Nicht angemeldet.'; end if;
 if rolle_ich() is distinct from 'teilnehmer' then raise 'Nur mit aktiver Rolle Teilnehmer kannst du eine höhere Rolle anfragen.'; end if;
 if r not in('schiessleiter','vorstand','admin') then raise 'Ungültige Rolle.'; end if;
 if exists(select 1 from profile where id=auth.uid() and r=any(rollen)) then raise 'Diese Rolle hast du bereits.'; end if;
 insert into rollenanfragen(nutzer,gewuenscht,grund) values(auth.uid(),r,left(nullif(trim(g),''),300));
 insert into nachrichten(nutzer,titel,text) values(auth.uid(),'Anfrage eingegangen','Deine Anfrage für eine höhere Rolle wurde an die Admins gesendet. Hier erfährst du das Ergebnis.');
exception when unique_violation then raise 'Du hast bereits eine offene Anfrage.';
end $$;

-- Nachricht bei geänderten ROLLEN (ein Wechsel der aktiven Rolle löst keine Nachricht aus)
create or replace function rolle_nachricht() returns trigger language plpgsql security definer set search_path=public as $$
declare namen jsonb:='{"teilnehmer":"Teilnehmer","schiessleiter":"Schießleiter","vorstand":"Vorstand","admin":"Admin"}'; neu text; liste text;
begin
 if new.konto and old.rollen is distinct from new.rollen then
  select string_agg(namen->>x,', ' order by array_position(array['admin','vorstand','schiessleiter','teilnehmer'],x)) into liste from unnest(new.rollen) x;
  select x into neu from unnest(new.rollen) x where not (x=any(old.rollen)) limit 1;
  insert into nachrichten(nutzer,titel,text) values(new.id,'Deine Rollen wurden geändert',
   case when current_setting('app.anfrage',true)='1' and neu is not null then 'Deine Anfrage wurde genehmigt. Du hast jetzt zusätzlich die Rolle „'||(namen->>neu)||'“.'
        else 'Ein Admin hat deine Rollen geändert.' end
   ||' Deine Rollen: '||liste||'. Die aktive Rolle wählst du oben im Kopfbereich.');
 end if;
 return new;
end $$;
drop trigger if exists rolle_info on profile;
create trigger rolle_info after update of rollen on profile for each row execute function rolle_nachricht();

-- Status-Mail: Wechsel der aktiven Rolle ist keine Benutzeränderung
create or replace function status_mail_senden() returns trigger language plpgsql security definer set search_path=public,extensions as $$
declare e record; payload jsonb;
begin
 if tg_op='DELETE' then if old.konto is false then return old; end if; elsif new.konto is false then return new; end if;
 begin
  select url,secret,aktiv into e from intern_einstellungen where id=1;
  if e.aktiv and e.url is not null and e.secret is not null then
   if tg_op='INSERT' then payload:=jsonb_build_object('art','INSERT','record',to_jsonb(new));
   elsif tg_op='UPDATE' then
    if (to_jsonb(new)-'widgets'-'rolle')=(to_jsonb(old)-'widgets'-'rolle') then return new; end if;
    payload:=jsonb_build_object('art','UPDATE','record',to_jsonb(new),'old_record',to_jsonb(old));
   else payload:=jsonb_build_object('art','DELETE','old_record',to_jsonb(old)); end if;
   perform net.http_post(url:=e.url,body:=payload,headers:=jsonb_build_object('Content-Type','application/json','x-webhook-secret',e.secret),timeout_milliseconds:=5000);
  end if;
 exception when others then null;
 end;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;

-- Konto löschen: der letzte Admin darf nicht gehen
create or replace function loesche_mein_konto() returns void language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is null then raise 'Nicht angemeldet.'; end if;
 if exists(select 1 from profile where id=auth.uid() and 'admin'=any(rollen)) and (select count(*) from profile where 'admin'=any(rollen) and konto)<2 then raise 'Zuerst einen zweiten Admin ernennen.'; end if;
 delete from auth.users where id=auth.uid();
end $$;

-- 2) Gespeicherte Waffen je Benutzer (Vorauswahl bei der nächsten Anmeldung)
alter table anmeldungen add column if not exists waffenart text check(waffenart in('kurz','lang'));
create table if not exists waffen(id bigint generated always as identity primary key, nutzer uuid not null references profile on delete cascade,
 bezeichnung text not null check(length(bezeichnung) between 1 and 80), kaliber text not null check(length(kaliber) between 1 and 40),
 waffenart text check(waffenart in('kurz','lang')), zuletzt timestamptz not null default now(), unique(nutzer,bezeichnung,kaliber));
alter table waffen enable row level security;
drop policy if exists eigene on waffen; create policy eigene on waffen for select to authenticated using(nutzer=auth.uid());
drop policy if exists entfernen on waffen; create policy entfernen on waffen for delete to authenticated using(nutzer=auth.uid());
revoke all on waffen from anon, authenticated; grant select,delete on waffen to authenticated;
create or replace function waffe_merken() returns trigger language plpgsql security definer set search_path=public as $$
begin
 if new.waffe is null or new.waffe in('','–') or new.kaliber in('','–') then return new; end if;
 if not exists(select 1 from profile where id=new.nutzer and konto) then return new; end if;
 insert into waffen(nutzer,bezeichnung,kaliber,waffenart) values(new.nutzer,new.waffe,new.kaliber,new.waffenart)
 on conflict(nutzer,bezeichnung,kaliber) do update set zuletzt=now(),waffenart=coalesce(excluded.waffenart,waffen.waffenart);
 delete from waffen where id in(select id from waffen where nutzer=new.nutzer order by zuletzt desc offset 30);
 return new;
end $$;
drop trigger if exists waffe_merken on anmeldungen;
create trigger waffe_merken after insert on anmeldungen for each row execute function waffe_merken();
insert into waffen(nutzer,bezeichnung,kaliber) select distinct on (a.nutzer,a.waffe,a.kaliber) a.nutzer,a.waffe,a.kaliber from anmeldungen a join profile p on p.id=a.nutzer and p.konto
 where a.waffe not in('','–') and a.kaliber not in('','–') on conflict do nothing;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;

-- Update 24: Mitteilungen von Schießleitern, Vorstand und Admins an Teilnehmer
-- Voraussetzung: 1- bis 3-update-*.sql wurden ausgeführt.

create table if not exists mitteilungen(id bigint generated always as identity primary key,
 absender uuid references profile on delete set null, absender_name text not null,
 betreff text not null check(length(betreff) between 1 and 120), text text not null check(length(text) between 1 and 600),
 ziel text not null check(length(ziel)<=200), wichtig boolean not null default false, anzahl int not null default 0, erstellt timestamptz not null default now());
alter table mitteilungen enable row level security;
revoke all on mitteilungen from anon, authenticated;          -- kein direkter Zugriff, nur über die Funktionen unten

alter table nachrichten add column if not exists mitteilung bigint references mitteilungen on delete cascade,
 add column if not exists absender_name text, add column if not exists wichtig boolean not null default false;

-- Senden: Berechtigung nach AKTIVER Rolle. Schießleiter: Teilnehmer eines Wettkampfs. Vorstand und Admin: zusätzlich alle oder eine Person.
create or replace function mitteilung_senden(z text,t bigint,d text,p uuid,b text,x text,w boolean) returns jsonb
language plpgsql security definer set search_path=public as $$
declare meine text:=rolle_ich(); absname text; m bigint; ziele text; ids uuid[]; ohne int:=0; n int;
begin
 if auth.uid() is null or meine is null or meine not in('schiessleiter','vorstand','admin') then raise 'Keine Berechtigung zum Senden von Mitteilungen.'; end if;
 b:=trim(coalesce(b,'')); x:=trim(coalesce(x,''));
 if length(b) not between 1 and 120 then raise 'Betreff: 1 bis 120 Zeichen.'; end if;
 if length(x) not between 1 and 600 then raise 'Text: 1 bis 600 Zeichen.'; end if;
 if (select count(*) from mitteilungen where absender=auth.uid() and erstellt>now()-interval '1 hour')>=20 then raise 'Zu viele Mitteilungen in kurzer Zeit. Bitte später erneut versuchen.'; end if;
 select coalesce(nullif(trim(vorname||' '||nachname),''),email,'Turnierleitung') into absname from profile where id=auth.uid();
 absname:=absname||' ('||case meine when 'schiessleiter' then 'Schießleiter' when 'vorstand' then 'Vorstand' else 'Admin' end||')';
 if z='wettkampf' then
  if t is null then raise 'Bitte einen Wettkampf wählen.'; end if;
  select titel into ziele from turniere where id=t;
  if not found then raise 'Wettkampf nicht gefunden.'; end if;
  ziele:='Teilnehmer von „'||ziele||'“'||coalesce(' ('||d||')','');
  select coalesce(array_agg(distinct a.nutzer) filter(where pr.konto and 'teilnehmer'=any(pr.rollen) and a.nutzer<>auth.uid()),'{}'),
         count(distinct a.nutzer) filter(where not pr.konto)
   into ids,ohne from anmeldungen a join profile pr on pr.id=a.nutzer where a.turnier=t and (d is null or a.disziplin=d);
 elsif z='alle' then
  if meine not in('vorstand','admin') then raise 'Nur Vorstand und Admin dürfen an alle Teilnehmer senden.'; end if;
  ziele:='Alle Teilnehmer';
  select coalesce(array_agg(id),'{}') into ids from profile where konto and 'teilnehmer'=any(rollen) and id<>auth.uid();
  select count(*) into ohne from profile where not konto;
 elsif z='person' then
  if meine not in('vorstand','admin') then raise 'Nur Vorstand und Admin dürfen an einzelne Personen senden.'; end if;
  if p is null or p=auth.uid() then raise 'Bitte eine andere Person wählen.'; end if;
  select coalesce(nullif(trim(vorname||' '||nachname),''),email) into ziele from profile where id=p and konto;
  if not found then raise 'Empfänger nicht gefunden oder ohne Konto.'; end if;
  ids:=array[p];
 else raise 'Ungültige Zielgruppe.'; end if;
 n:=coalesce(cardinality(ids),0);
 if n=0 then raise exception '%','Keine Empfänger mit Konto gefunden.'||case when ohne>0 then ' ('||ohne||' Teilnehmer ohne Konto können keine Mitteilung erhalten.)' else '' end; end if;
 if n>500 then raise 'Höchstens 500 Empfänger je Mitteilung.'; end if;
 insert into mitteilungen(absender,absender_name,betreff,text,ziel,wichtig,anzahl) values(auth.uid(),absname,b,x,ziele,coalesce(w,false),n) returning id into m;
 insert into nachrichten(nutzer,titel,text,absender_name,wichtig,mitteilung) select u,b,x,absname,coalesce(w,false),m from unnest(ids) u;
 delete from nachrichten where gelesen and erstellt<now()-interval '180 days';   -- Datensparsamkeit: gelesene Nachrichten nach 180 Tagen löschen
 return jsonb_build_object('anzahl',n,'ohne_konto',ohne);
end $$;

-- Gesendete Mitteilungen mit Lesestatus (eigene; Admins sehen alle)
create or replace function meine_mitteilungen() returns table(id bigint,erstellt timestamptz,betreff text,ziel text,anzahl int,gelesen bigint,wichtig boolean,absender_name text)
language sql stable security definer set search_path=public as $$
 select m.id,m.erstellt,m.betreff,m.ziel,m.anzahl,(select count(*) from nachrichten n where n.mitteilung=m.id and n.gelesen),m.wichtig,m.absender_name
 from mitteilungen m where rolle_ich() in('schiessleiter','vorstand','admin') and (m.absender=auth.uid() or rolle_ich()='admin') order by m.erstellt desc limit 30 $$;

-- Zurückziehen: entfernt die Mitteilung bei allen Empfängern
create or replace function mitteilung_zurueckziehen(m bigint) returns void language plpgsql security definer set search_path=public as $$
begin
 if rolle_ich() is null or rolle_ich() not in('schiessleiter','vorstand','admin') then raise 'Keine Berechtigung.'; end if;
 delete from mitteilungen where id=m and (absender=auth.uid() or rolle_ich()='admin');
 if not found then raise 'Mitteilung nicht gefunden.'; end if;
end $$;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;

-- Update 25: Zwei-Faktor-Anmeldung (TOTP, z. B. Microsoft Authenticator) sowie Sicherheits- und Datenschutz-Härtung
-- Voraussetzung: 1- bis 4-update-*.sql wurden ausgeführt. Das Skript ist wiederholbar.

-- 1) Status-Spalten (der Schlüssel selbst liegt nur in der Anmeldung von Supabase, nie in diesen Tabellen)
alter table profile add column if not exists zwei_faktor boolean not null default false,
 add column if not exists zwei_faktor_gewuenscht boolean not null default false;

-- 2) Ist die zweite Stufe erfüllt? Nur Benutzer mit bestätigtem Authenticator müssen "aal2" haben, alle anderen bleiben unverändert.
create or replace function mfa_ok() returns boolean language sql stable security definer set search_path=public as $$
 select auth.uid() is not null and (coalesce(auth.jwt()->>'aal','')='aal2'
  or not exists(select 1 from auth.mfa_factors f where f.user_id=auth.uid() and f.status='verified')) $$;

-- 3) Ohne zweite Stufe gibt es keine Rolle und damit keine Rechte (betrifft alle Verwaltungsfunktionen und Richtlinien)
create or replace function rolle_ich() returns text language sql stable security definer set search_path=public as $$
 select case when mfa_ok() then rolle end from profile where id=auth.uid() $$;

-- 4) Zusätzlich auf allen Datentabellen: Zugriff nur mit erfüllter zweiter Stufe (restriktive Richtlinie)
do $$ declare t text; begin
 foreach t in array array['profile','turniere','disziplinen','termine','anmeldungen','turnier_disziplinen','nachrichten','rollenanfragen','waffen'] loop
  execute format('drop policy if exists mfa on %I',t);
  execute format('create policy mfa on %I as restrictive for all to authenticated using((select mfa_ok())) with check((select mfa_ok()))',t);
 end loop; end $$;

-- 5) Selbstbedienungs-Funktionen mit Prüfung der zweiten Stufe
create or replace function setze_name(v text,n text) returns void language plpgsql security definer set search_path=public as $$
begin
 if not mfa_ok() then raise 'Zweite Anmeldestufe erforderlich.'; end if;
 v:=trim(v); n:=trim(n);
 if length(v) not between 1 and 60 or length(n) not between 1 and 60 then raise 'Vor- und Nachname müssen 1 bis 60 Zeichen lang sein.'; end if;
 update profile set vorname=v,nachname=n where id=auth.uid();
end $$;
create or replace function setze_anonym(wert boolean) returns void language plpgsql security definer set search_path=public as $$
begin if not mfa_ok() then raise 'Zweite Anmeldestufe erforderlich.'; end if; update profile set anonym=wert where id=auth.uid(); end $$;
create or replace function setze_widgets(w jsonb) returns void language plpgsql security definer set search_path=public as $$
begin if not mfa_ok() then raise 'Zweite Anmeldestufe erforderlich.'; end if; update profile set widgets=w where id=auth.uid(); end $$;
create or replace function nachricht_gelesen(n bigint default null) returns void language plpgsql security definer set search_path=public as $$
begin if not mfa_ok() then raise 'Zweite Anmeldestufe erforderlich.'; end if; update nachrichten set gelesen=true where nutzer=auth.uid() and (n is null or id=n); end $$;
create or replace function rolle_wechseln(r text) returns void language plpgsql security definer set search_path=public as $$
begin
 if not mfa_ok() then raise 'Zweite Anmeldestufe erforderlich.'; end if;
 update profile set rolle=r where id=auth.uid() and konto and r=any(rollen);
 if not found then raise 'Diese Rolle ist dir nicht zugewiesen.'; end if;
end $$;
create or replace function loesche_mein_konto() returns void language plpgsql security definer set search_path=public as $$
begin
 if not mfa_ok() then raise 'Zweite Anmeldestufe erforderlich.'; end if;
 if exists(select 1 from profile where id=auth.uid() and 'admin'=any(rollen)) and (select count(*) from profile where 'admin'=any(rollen) and konto)<2 then raise 'Zuerst einen zweiten Admin ernennen.'; end if;
 delete from auth.users where id=auth.uid();
end $$;
create or replace function buchen(a bigint,s bigint) returns void language plpgsql security definer set search_path=public as $$
declare t bigint; p int; begin
 if not mfa_ok() then raise 'Zweite Anmeldestufe erforderlich.'; end if;
 select turnier into t from anmeldungen where id=a and nutzer=auth.uid();
 if t is null or offen(t) then raise 'Buchung noch nicht möglich.'; end if;
 select plaetze into p from termine where id=s and turnier=t and start>now() for update;
 if p is null or (select count(*) from anmeldungen where termin=s and id<>a)>=p then raise 'Termin ist nicht mehr frei.'; end if;
 update anmeldungen set termin=s where id=a; end $$;

-- 6) Registrierung: Wunsch nach 2FA merken (Einrichtung erfolgt nach der ersten Anmeldung). Die Rolle ist immer Teilnehmer.
create or replace function neuer_nutzer() returns trigger language plpgsql security definer set search_path=public as $$
declare zf boolean:=coalesce(new.raw_user_meta_data->>'zwei_faktor','')='true';
begin
 insert into profile(id,email,vorname,nachname,rolle,konto,zwei_faktor_gewuenscht)
 values(new.id,new.email,left(coalesce(new.raw_user_meta_data->>'vorname',''),60),left(coalesce(new.raw_user_meta_data->>'nachname',''),60),'teilnehmer',true,zf);
 if zf then
  insert into nachrichten(nutzer,titel,text) values(new.id,'Zwei-Faktor-Anmeldung einrichten','Du hast bei der Registrierung die Zwei-Faktor-Anmeldung gewählt. Richte sie jetzt unter „Mein Konto“ mit der Microsoft Authenticator App ein.');
 end if;
 return new;
end $$;

-- 7) Status der Zwei-Faktor-Anmeldung aus der Anmeldung von Supabase übernehmen (nicht vom Browser vorgegeben)
create or replace function zwei_faktor_aktualisieren(ziel uuid) returns void language plpgsql security definer set search_path=public as $$
declare neu boolean;
begin
 select exists(select 1 from auth.mfa_factors where user_id=ziel and status='verified') into neu;
 update profile set zwei_faktor=neu,zwei_faktor_gewuenscht=case when neu then false else zwei_faktor_gewuenscht end
  where id=ziel and (zwei_faktor is distinct from neu or (neu and zwei_faktor_gewuenscht));
end $$;
create or replace function zwei_faktor_sync() returns void language plpgsql security definer set search_path=public as $$
begin if not mfa_ok() then raise 'Zweite Anmeldestufe erforderlich.'; end if; perform zwei_faktor_aktualisieren(auth.uid()); end $$;
create or replace function setze_zwei_faktor_wunsch(w boolean) returns void language plpgsql security definer set search_path=public as $$
begin if not mfa_ok() then raise 'Zweite Anmeldestufe erforderlich.'; end if; update profile set zwei_faktor_gewuenscht=coalesce(w,false) where id=auth.uid() and konto; end $$;
create or replace function mfa_faktor_geaendert() returns trigger language plpgsql security definer set search_path=public as $$
begin perform zwei_faktor_aktualisieren(coalesce(new.user_id,old.user_id)); return coalesce(new,old); end $$;
do $$ begin
 drop trigger if exists mfa_sync on auth.mfa_factors;
 create trigger mfa_sync after insert or update or delete on auth.mfa_factors for each row execute function mfa_faktor_geaendert();
exception when others then raise notice 'Hinweis: Auslöser auf auth.mfa_factors nicht möglich (%). Die App gleicht den Status selbst ab.',sqlerrm; end $$;

-- Sicherheitshinweis an den Benutzer, wenn sich sein 2FA-Status ändert
create or replace function zwei_faktor_nachricht() returns trigger language plpgsql security definer set search_path=public as $$
begin
 if new.konto and old.zwei_faktor is distinct from new.zwei_faktor then
  insert into nachrichten(nutzer,titel,text) values(new.id,'Sicherheitshinweis: Zwei-Faktor-Anmeldung '||case when new.zwei_faktor then 'aktiviert' else 'deaktiviert' end,
   case when new.zwei_faktor then 'Für dein Konto ist jetzt die Zwei-Faktor-Anmeldung aktiv. Bei der Anmeldung brauchst du zusätzlich den Code aus der Authenticator App.'
        else 'Die Zwei-Faktor-Anmeldung wurde für dein Konto deaktiviert. Warst du das nicht, ändere sofort dein Passwort und informiere einen Admin.' end);
 end if;
 return new;
end $$;
drop trigger if exists zf_info on profile;
create trigger zf_info after update of zwei_faktor on profile for each row execute function zwei_faktor_nachricht();

-- Notfall: Admin setzt die 2FA eines Benutzers zurück (z. B. Handy verloren)
create or replace function mfa_zuruecksetzen(u uuid) returns void language plpgsql security definer set search_path=public as $$
begin
 if rolle_ich() is distinct from 'admin' or u=auth.uid() then raise 'Nur Admins mit aktiver Rolle Admin, und nicht für das eigene Konto.'; end if;
 if not exists(select 1 from profile where id=u and konto) then raise 'Benutzer nicht gefunden oder ohne Konto.'; end if;
 delete from auth.mfa_factors where user_id=u;
 perform zwei_faktor_aktualisieren(u);
 insert into nachrichten(nutzer,titel,text) values(u,'Zwei-Faktor-Anmeldung zurückgesetzt','Ein Admin hat deine Zwei-Faktor-Anmeldung zurückgesetzt. Du kannst sie unter „Mein Konto“ neu einrichten.');
end $$;

-- 8) Datenschutz: Absendername bei Löschung eines Kontos entfernen (Recht auf Löschung)
create or replace function absender_anonymisieren() returns trigger language plpgsql security definer set search_path=public as $$
begin
 update nachrichten set absender_name='Gelöschter Benutzer' where mitteilung in(select id from mitteilungen where absender=old.id);
 update mitteilungen set absender_name='Gelöschter Benutzer' where absender=old.id;
 return old;
end $$;
drop trigger if exists absender_weg on profile;
create trigger absender_weg before delete on profile for each row execute function absender_anonymisieren();

-- 9) Angriffsfläche verkleinern: ungenutzte alte Funktion entfernen, Sequenzen schließen
drop function if exists termine_erzeugen(bigint,date,date,int[],time,time,int,int);
revoke all on all sequences in schema public from anon, authenticated;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
revoke execute on function zwei_faktor_aktualisieren(uuid), mfa_faktor_geaendert() from authenticated;   -- nur intern

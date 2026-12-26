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

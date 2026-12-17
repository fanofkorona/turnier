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

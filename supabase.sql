-- ============================================================
-- Sorteio de fim de ano - banco de dados (Supabase)
-- Cole este arquivo inteiro em: Supabase > SQL Editor > New query > Run
-- ANTES de rodar, troque TROQUE_ESTA_SENHA (linha marcada) pela senha do organizador.
-- ============================================================

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.participants (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 80),
  area text not null check (char_length(area) between 1 and 80),
  name_key text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.settings (
  key text primary key,
  value jsonb not null
);

create table if not exists public.draw_result (
  id int primary key default 1 check (id = 1),
  winners jsonb not null,
  published boolean not null default false,
  created_at timestamptz not null default now()
);

-- Sem policies: ninguem le/escreve as tabelas direto. So pelas funcoes abaixo.
alter table public.participants enable row level security;
alter table public.settings enable row level security;
alter table public.draw_result enable row level security;

-- Configuracao inicial (premios e senha do organizador)
insert into public.settings (key, value) values
  ('open', 'true'::jsonb),
  ('areas', '["Call Center","Super Atendimento","Emissão","Faturamento","Sinistros","BackOffice","Performance & Qualidade","Produtos Digitais","UX","PM"]'::jsonb),
  ('prizes', '[{"name":"Panetone Dengo","qty":3},{"name":"Kit de chocolates Dengo","qty":3},{"name":"Panetone Cacau Show","qty":1},{"name":"Panetone","qty":1},{"name":"Vinho","qty":1},{"name":"Cesta de Natal","qty":1},{"name":"Kit de café","qty":3},{"name":"Mixer Oster","qty":1},{"name":"Headphone com cancelamento de ruído","qty":1},{"name":"JBL Go Essential","qty":2},{"name":"Mochila","qty":1},{"name":"Copo Stanley Quencher","qty":2},{"name":"Garrafa térmica Stanley","qty":2}]'::jsonb)
on conflict (key) do nothing;

insert into public.settings (key, value)
values ('admin_pass_hash', to_jsonb(extensions.crypt('TROQUE_ESTA_SENHA', extensions.gen_salt('bf'))))  -- <<< TROQUE A SENHA AQUI
on conflict (key) do nothing;

-- ---------- auxiliares (nao expostas) ----------
create or replace function public._norm(t text) returns text
language sql immutable as $$
  select lower(regexp_replace(
    translate(trim(t),
      'áàâãäéèêëíìîïóòôõöúùûüçñÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ',
      'aaaaaeeeeiiiiooooouuuucnAAAAAEEEEIIIIOOOOOUUUUCN'),
    '\s+', ' ', 'g'))
$$;

create or replace function public._check(p_pass text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare h text;
begin
  select value #>> '{}' into h from settings where key = 'admin_pass_hash';
  if h is null or p_pass is null or crypt(p_pass, h) <> h then
    raise exception 'Senha invalida';
  end if;
end $$;

revoke all on function public._check(text) from public, anon, authenticated;

-- ---------- publicas (qualquer pessoa) ----------
create or replace function public.get_public() returns jsonb
language sql security definer set search_path = public as $$
  select jsonb_build_object(
    'open', coalesce((select value from settings where key = 'open'), 'true'::jsonb),
    'areas', coalesce((select value from settings where key = 'areas'), '[]'::jsonb),
    'prizes', coalesce((select value from settings where key = 'prizes'), '[]'::jsonb),
    'result', (select winners from draw_result where published)
  )
$$;

create or replace function public.register(p_name text, p_area text) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if (select value from settings where key = 'open') = 'false'::jsonb then
    raise exception 'Inscricoes encerradas';
  end if;
  if exists (select 1 from draw_result) then
    raise exception 'O sorteio ja foi realizado';
  end if;
  p_name := trim(coalesce(p_name, ''));
  p_area := trim(coalesce(p_area, ''));
  if p_name = '' or p_area = '' then
    raise exception 'Informe nome e area';
  end if;
  insert into participants (name, area, name_key)
  values (left(p_name, 80), left(p_area, 80), _norm(p_name))
  returning id into v_id;
  return v_id;
end $$;


create or replace function public.admin_set_config(p_pass text, p_open boolean, p_areas jsonb, p_prizes jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  insert into settings values ('open', to_jsonb(p_open)) on conflict (key) do update set value = excluded.value;
  insert into settings values ('areas', coalesce(p_areas, '[]'::jsonb)) on conflict (key) do update set value = excluded.value;
  insert into settings values ('prizes', coalesce(p_prizes, '[]'::jsonb)) on conflict (key) do update set value = excluded.value;
end $$;

create or replace function public.admin_delete(p_pass text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  delete from participants where id = p_id;
end $$;

-- Mantem so a inscricao mais recente de cada nome (ignora maiusculas, acentos e espacos extras)
create or replace function public.admin_remove_dups(p_pass text) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  perform _check(p_pass);
  with d as (
    select id, row_number() over (partition by name_key order by created_at desc) rn from participants
  ), del as (
    delete from participants where id in (select id from d where rn > 1) returning 1
  )
  select count(*) into n from del;
  return n;
end $$;


create or replace function public.admin_publish(p_pass text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  update draw_result set published = true where id = 1;
end $$;

create or replace function public.admin_reset(p_pass text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  delete from draw_result where id = 1;
end $$;

-- ---------- sorteio equilibrado por area; "Outros" fica fora do sorteio ----------
-- Quem escolheu "Outros" (ou uma area fora da lista) nao participa do sorteio.
create or replace function public._eligible(p_area text, p_areas jsonb) returns boolean
language sql immutable set search_path = public as $$
  select _norm(p_area) <> 'outros'
     and ( coalesce(jsonb_array_length(p_areas), 0) = 0
           or exists (select 1 from jsonb_array_elements_text(p_areas) a where _norm(a) = _norm(p_area)) )
$$;
revoke all on function public._eligible(text, jsonb) from public, anon, authenticated;

create or replace function public.admin_get(p_pass text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_areas jsonb;
begin
  perform _check(p_pass);
  select value into v_areas from settings where key = 'areas';
  return jsonb_build_object(
    'participants', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', id, 'name', name, 'area', area, 'created_at', created_at,
        'dup', rn > 1, 'eligible', _eligible(area, v_areas)
      ) order by created_at)
      from (
        select p.*, row_number() over (partition by name_key order by created_at desc) rn
        from participants p
      ) x
    ), '[]'::jsonb),
    'config', jsonb_build_object(
      'open', coalesce((select value from settings where key = 'open'), 'true'::jsonb),
      'areas', coalesce(v_areas, '[]'::jsonb),
      'prizes', coalesce((select value from settings where key = 'prizes'), '[]'::jsonb)
    ),
    'result', (select jsonb_build_object('winners', winners, 'published', published) from draw_result)
  );
end $$;

-- Sorteio em rodadas por area: cada rodada sorteia 1 pessoa de cada area (areas em ordem
-- aleatoria), ate acabarem os premios. Depois, cada tipo de premio e espalhado pelas areas
-- com menos premios daquele tipo. Ignora duplicatas e quem esta em "Outros".
create or replace function public.admin_draw(p_pass text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_prizes jsonb; v_areas jsonb;
  v_k int; v_cnt int := 0; v_round int := 1; v_max int;
  r record; v_id uuid; v_w jsonb;
begin
  perform _check(p_pass);
  if exists (select 1 from draw_result) then
    raise exception 'Ja existe um resultado. Apague antes de sortear de novo';
  end if;
  select value into v_prizes from settings where key = 'prizes';
  select value into v_areas from settings where key = 'areas';

  drop table if exists _el;
  drop table if exists _pz;
  create temp table _el (id uuid, name text, area text, akey text, rnk int,
                         picked boolean default false, prize text, pord int) on commit drop;
  create temp table _pz (pname text, pord int, tqty int) on commit drop;

  insert into _el (id, name, area, akey, rnk)
  select id, name, area, akey, row_number() over (partition by akey order by random())
  from (
    select distinct on (name_key) id, name, area, _norm(area) as akey
    from participants order by name_key, created_at desc
  ) u
  where _eligible(area, v_areas);

  insert into _pz (pname, pord, tqty)
  select p.elem ->> 'name', p.ord, greatest(0, coalesce((p.elem ->> 'qty')::int, 0))
  from jsonb_array_elements(coalesce(v_prizes, '[]'::jsonb)) with ordinality p(elem, ord),
       generate_series(1, greatest(0, coalesce((p.elem ->> 'qty')::int, 0)));

  v_k := least((select count(*) from _pz), (select count(*) from _el));
  if v_k = 0 then
    raise exception 'Sem inscritos elegiveis ou sem premios cadastrados';
  end if;
  select max(rnk) into v_max from _el;

  -- 1) escolhe os ganhadores, uma pessoa de cada area por rodada
  while v_cnt < v_k and v_round <= v_max loop
    for r in select akey from (select distinct akey from _el where rnk = v_round) t order by random() loop
      exit when v_cnt >= v_k;
      update _el set picked = true where rnk = v_round and akey = r.akey;
      v_cnt := v_cnt + 1;
    end loop;
    v_round := v_round + 1;
  end loop;

  -- 2) distribui os premios: raros primeiro, cada tipo espalhado entre areas diferentes
  for r in select pname, pord from _pz order by tqty, pord, random() loop
    v_id := null;
    select e.id into v_id from _el e
    where e.picked and e.prize is null
    order by (select count(*) from _el x where x.akey = e.akey and x.prize = r.pname), random()
    limit 1;
    exit when v_id is null;
    update _el set prize = r.pname, pord = r.pord where id = v_id;
  end loop;

  select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'area', area, 'prize', prize) order by pord, name)
  into v_w from _el where prize is not null;

  insert into draw_result (id, winners, published) values (1, v_w, false)
  on conflict (id) do update set winners = excluded.winners, published = false, created_at = now();
  return v_w;
end $$;

-- ============ Preferencias e pesos por area ============

alter table public.participants add column if not exists answers jsonb not null default '[]'::jsonb;

-- Perguntas iniciais (editaveis no painel do organizador) e peso da preferencia
insert into public.settings (key, value) values
  ('questions', '[{"id":"doces","text":"Você é do time dos doces e chocolates?","prizes":["Panetone Dengo","Kit de chocolates Dengo","Panetone Cacau Show","Panetone"]},{"id":"ceia","text":"Gosta de vinho ou de uma ceia caprichada?","prizes":["Vinho","Cesta de Natal"]},{"id":"cafe","text":"O café é essencial no seu dia?","prizes":["Kit de café"]},{"id":"cozinha","text":"Você gosta de cozinhar ou de preparar umas receitas?","prizes":["Mixer Oster"]},{"id":"musica","text":"Você curte música?","prizes":["JBL Go Essential","Headphone com cancelamento de ruído"]},{"id":"foco","text":"Costuma usar fone para se concentrar ou para viajar?","prizes":["Headphone com cancelamento de ruído"]},{"id":"dia","text":"Anda sempre com mochila, copo ou garrafa de água?","prizes":["Mochila","Copo Stanley Quencher","Garrafa térmica Stanley"]}]'::jsonb),
  ('pref_boost', '4'::jsonb),
  ('area_weights', '{}'::jsonb)
on conflict (key) do nothing;

-- Assinaturas antigas saem, para nao haver duas versoes da mesma funcao
drop function if exists public.register(text, text);
drop function if exists public.admin_set_config(text, boolean, jsonb, jsonb);
drop function if exists public.admin_set_config(text, boolean, jsonb, jsonb, jsonb, numeric);

-- Funcoes de apoio (repetidas aqui para este arquivo funcionar sozinho, mesmo em banco mais antigo)
create or replace function public._eligible(p_area text, p_areas jsonb) returns boolean
language sql immutable set search_path = public as $$
  select _norm(p_area) <> 'outros'
     and ( coalesce(jsonb_array_length(p_areas), 0) = 0
           or exists (select 1 from jsonb_array_elements_text(p_areas) a where _norm(a) = _norm(p_area)) )
$$;
revoke all on function public._eligible(text, jsonb) from public, anon, authenticated;

create or replace function public.admin_publish(p_pass text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  update draw_result set published = true where id = 1;
end $$;

create or replace function public.admin_reset(p_pass text) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  delete from draw_result where id = 1;
end $$;

create or replace function public.get_public() returns jsonb
language sql security definer set search_path = public as $$
  select jsonb_build_object(
    'open', coalesce((select value from settings where key = 'open'), 'true'::jsonb),
    'areas', coalesce((select value from settings where key = 'areas'), '[]'::jsonb),
    'prizes', coalesce((select value from settings where key = 'prizes'), '[]'::jsonb),
    'questions', coalesce((select value from settings where key = 'questions'), '[]'::jsonb),
    'result', (select winners from draw_result where published)
  )
$$;

create or replace function public.register(p_name text, p_area text, p_answers jsonb default '[]'::jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_ans jsonb; v_q jsonb;
begin
  if (select value from settings where key = 'open') = 'false'::jsonb then
    raise exception 'Inscricoes encerradas';
  end if;
  if exists (select 1 from draw_result) then
    raise exception 'O sorteio ja foi realizado';
  end if;
  p_name := trim(coalesce(p_name, ''));
  p_area := trim(coalesce(p_area, ''));
  if p_name = '' or p_area = '' then
    raise exception 'Informe nome e area';
  end if;
  select value into v_q from settings where key = 'questions';
  -- guarda so respostas de perguntas que existem
  select coalesce(jsonb_agg(a), '[]'::jsonb) into v_ans
  from jsonb_array_elements_text(case when jsonb_typeof(p_answers) = 'array' then p_answers else '[]'::jsonb end) a
  where a in (select q ->> 'id' from jsonb_array_elements(coalesce(v_q, '[]'::jsonb)) q);
  insert into participants (name, area, name_key, answers)
  values (left(p_name, 80), left(p_area, 80), _norm(p_name), v_ans)
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.admin_get(p_pass text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_areas jsonb;
begin
  perform _check(p_pass);
  select value into v_areas from settings where key = 'areas';
  return jsonb_build_object(
    'participants', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', id, 'name', name, 'area', area, 'created_at', created_at,
        'dup', rn > 1, 'eligible', _eligible(area, v_areas), 'answers', answers
      ) order by created_at)
      from (
        select p.*, row_number() over (partition by name_key order by created_at desc) rn
        from participants p
      ) x
    ), '[]'::jsonb),
    'config', jsonb_build_object(
      'open', coalesce((select value from settings where key = 'open'), 'true'::jsonb),
      'areas', coalesce(v_areas, '[]'::jsonb),
      'prizes', coalesce((select value from settings where key = 'prizes'), '[]'::jsonb),
      'questions', coalesce((select value from settings where key = 'questions'), '[]'::jsonb),
      'boost', coalesce((select value from settings where key = 'pref_boost'), '4'::jsonb),
      'weights', coalesce((select value from settings where key = 'area_weights'), '{}'::jsonb)
    ),
    'result', (select jsonb_build_object('winners', winners, 'published', published) from draw_result)
  );
end $$;

create or replace function public.admin_set_config(p_pass text, p_open boolean, p_areas jsonb, p_prizes jsonb,
                                                   p_questions jsonb default null, p_boost numeric default null,
                                                   p_weights jsonb default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _check(p_pass);
  insert into settings values ('open', to_jsonb(p_open)) on conflict (key) do update set value = excluded.value;
  insert into settings values ('areas', coalesce(p_areas, '[]'::jsonb)) on conflict (key) do update set value = excluded.value;
  insert into settings values ('prizes', coalesce(p_prizes, '[]'::jsonb)) on conflict (key) do update set value = excluded.value;
  if p_questions is not null then
    insert into settings values ('questions', p_questions) on conflict (key) do update set value = excluded.value;
  end if;
  if p_weights is not null then
    insert into settings values ('area_weights', p_weights) on conflict (key) do update set value = excluded.value;
  end if;
  if p_boost is not null then
    insert into settings values ('pref_boost', to_jsonb(greatest(1, least(p_boost, 20)))) on conflict (key) do update set value = excluded.value;
  end if;
end $$;

-- Sorteio: cada brinde, um de cada vez (os mais raros primeiro).
--  1) Cota por area: total de brindes x peso da area / soma dos pesos.
--     Peso padrao = numero de inscritos da area (proporcional). O organizador pode definir pesos proprios.
--     Nenhuma area passa da sua cota (arredondada para cima), o que mantem a distribuicao bem proxima do esperado.
--  2) Dentro das areas que ainda tem cota, cada pessoa tem chance proporcional ao peso da area dividido pelo
--     numero de pessoas da area, multiplicado pela preferencia (se marcou algo ligado ao brinde).
--  3) Quem esta numa area que ja ganhou o mesmo brinde tem peso menor (espalha cada brinde).
-- Ignora duplicatas e quem esta em "Outros". Peso 0 tira a area do sorteio.
create or replace function public.admin_draw(p_pass text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_prizes jsonb; v_areas jsonb; v_questions jsonb; v_boost numeric; v_wts jsonb;
  r record; v_id uuid; v_w jsonb; v_units int; v_sum numeric;
begin
  perform _check(p_pass);
  if exists (select 1 from draw_result) then
    raise exception 'Ja existe um resultado. Apague antes de sortear de novo';
  end if;
  select value into v_prizes from settings where key = 'prizes';
  select value into v_areas from settings where key = 'areas';
  select value into v_questions from settings where key = 'questions';
  select coalesce((select value from settings where key = 'area_weights'), '{}'::jsonb) into v_wts;
  if jsonb_typeof(v_wts) <> 'object' then v_wts := '{}'::jsonb; end if;
  select coalesce((select (value #>> '{}')::numeric from settings where key = 'pref_boost'), 4) into v_boost;

  drop table if exists _el;
  drop table if exists _pz;
  drop table if exists _ar;
  create temp table _el (id uuid, name text, area text, akey text, likes text[] default '{}',
                         prize text, pord int) on commit drop;
  create temp table _pz (pname text, pord int, tqty int) on commit drop;
  create temp table _ar (akey text, cnt int, aw numeric, quota numeric) on commit drop;

  insert into _el (id, name, area, akey, likes)
  select u.id, u.name, u.area, u.akey,
         coalesce((
           select array_agg(distinct pz)
           from jsonb_array_elements(coalesce(v_questions, '[]'::jsonb)) q,
                jsonb_array_elements_text(coalesce(q -> 'prizes', '[]'::jsonb)) pz
           where (q ->> 'id') in (select jsonb_array_elements_text(coalesce(u.answers, '[]'::jsonb)))
         ), '{}'::text[])
  from (
    select distinct on (name_key) id, name, area, answers, _norm(area) as akey
    from participants order by name_key, created_at desc
  ) u
  where _eligible(u.area, v_areas);

  insert into _pz (pname, pord, tqty)
  select p.elem ->> 'name', p.ord, greatest(0, coalesce((p.elem ->> 'qty')::int, 0))
  from jsonb_array_elements(coalesce(v_prizes, '[]'::jsonb)) with ordinality p(elem, ord),
       generate_series(1, greatest(0, coalesce((p.elem ->> 'qty')::int, 0)));

  if (select count(*) from _pz) = 0 or (select count(*) from _el) = 0 then
    raise exception 'Sem inscritos elegiveis ou sem premios cadastrados';
  end if;

  -- peso de cada area: automatico (= numero de inscritos) ou o definido pelo organizador (area sem peso = 1)
  insert into _ar (akey, cnt, aw)
  select e.akey, count(*),
         case when v_wts = '{}'::jsonb then count(*)::numeric
              else greatest(0, coalesce((select (w.value #>> '{}')::numeric from jsonb_each(v_wts) w
                                         where _norm(w.key) = e.akey limit 1), 1)) end
  from _el e group by e.akey;

  select sum(aw) into v_sum from _ar;
  if coalesce(v_sum, 0) <= 0 then
    raise exception 'Todos os pesos de area estao zerados';
  end if;
  select least((select count(*) from _pz), (select coalesce(sum(cnt), 0) from _ar where aw > 0)) into v_units;
  update _ar set quota = v_units * aw / v_sum where aw >= 0;

  for r in select pname, pord from _pz order by tqty, pord, random() loop
    v_id := null;
    -- 1a tentativa: so areas que ainda tem cota
    select d.id into v_id from (
      select c.id, c.wins, ceil(a.quota - 1e-9) as cap,
             (case when r.pname = any(c.likes) then v_boost else 1 end) / (1 + 2.0 * c.same) * a.aw / a.cnt as w
      from (
        select e.id, e.likes, e.akey,
               (select count(*) from _el x where x.akey = e.akey and x.prize is not null) as wins,
               (select count(*) from _el x where x.akey = e.akey and x.prize = r.pname) as same
        from _el e where e.prize is null
      ) c join _ar a on a.akey = c.akey
    ) d
    where d.wins < d.cap and d.w > 0
    order by -ln(1 - random()) / d.w
    limit 1;
    -- 2a tentativa: se as cotas nao comportam (areas pequenas demais), libera as demais areas com peso
    if v_id is null then
      select d.id into v_id from (
        select c.id,
               (case when r.pname = any(c.likes) then v_boost else 1 end) / (1 + 2.0 * c.same) * a.aw / a.cnt as w
        from (
          select e.id, e.likes, e.akey,
                 (select count(*) from _el x where x.akey = e.akey and x.prize = r.pname) as same
          from _el e where e.prize is null
        ) c join _ar a on a.akey = c.akey
      ) d
      where d.w > 0
      order by -ln(1 - random()) / d.w
      limit 1;
    end if;
    exit when v_id is null;
    update _el set prize = r.pname, pord = r.pord where id = v_id;
  end loop;

  select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'area', area, 'prize', prize) order by pord, name)
  into v_w from _el where prize is not null;

  insert into draw_result (id, winners, published) values (1, v_w, false)
  on conflict (id) do update set winners = excluded.winners, published = false, created_at = now();
  return v_w;
end $$;

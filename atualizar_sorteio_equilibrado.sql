-- ============================================================
-- Sorteio equilibrado por area + "Outros" fora do sorteio
-- Cole este arquivo inteiro no SQL Editor do Supabase e clique em Run.
-- Pode rodar mais de uma vez sem problema.
-- ============================================================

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

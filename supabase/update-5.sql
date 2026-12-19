-- À exécuter après update-4.sql : contrôles serveur sur les commandes, points gagnés mémorisés par commande
alter table orders add column if not exists points_earned int;

create or replace function place_order(p_items jsonb,p_customer jsonb,p_use_points bool default false) returns jsonb language plpgsql security definer set search_path=public as $$
declare it jsonb;pr products;sp numeric;pc int;q int;qt int:=0;sub int:=0;lines jsonb:='[]';st jsonb;lo jsonb;pd int:=0;pu int:=0;sh int;tot int;rf text;ea int:=0;pts int;fa int;fq int;uid uuid:=auth.uid();on_ bool;gv text;
begin
 -- Limites anti-abus : nombre de lignes, taille des coordonnées client
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items) not between 1 and 30 then raise exception 'Panier invalide';end if;
 if jsonb_typeof(p_customer)<>'object' or length(p_customer::text)>2000 then raise exception 'Coordonnées invalides';end if;
 select value into st from settings where key='store';select value into lo from settings where key='loyalty';on_:=coalesce((lo->>'enabled')::bool,false);
 for it in select value from jsonb_array_elements(p_items) loop
  q:=(it->>'q')::int;if q<1 or q>20 then raise exception 'Quantité invalide';end if;qt:=qt+q;
  gv:=upper(left(coalesce(it->>'grav',''),3));
  select * into pr from products where id=(it->>'id')::bigint and active;if not found then raise exception 'Produit indisponible';end if;
  select (s.v->>'price')::numeric into sp from jsonb_array_elements(pr.sizes) as s(v) where s.v->>'label'=it->>'size';if sp is null then raise exception 'Format invalide';end if;
  select coalesce(max(percent),0) into pc from discounts d where active and (starts_at is null or starts_at<=now()) and (ends_at is null or ends_at>=now()) and (pr.id=any(product_ids) or category_id=pr.category_id);
  sub:=sub+round(sp*(100-pc)/100)*q;
  lines:=lines||jsonb_build_object('name',pr.name,'size',it->>'size','q',q,'price',round(sp*(100-pc)/100),'grav',gv);
 end loop;
 if p_use_points and uid is not null and on_ then select points into pts from profiles where id=uid;if pts>=(lo->>'redeem_cost')::int then pu:=(lo->>'redeem_cost')::int;pd:=round(sub*(lo->>'redeem_percent')::numeric/100);end if;end if;
 fa:=coalesce((st->>'free_ship_from')::int,0);fq:=coalesce((st->>'free_ship_min_items')::int,0);
 sh:=case when (fa>0 and sub-pd>=fa) or (fq>0 and qt>=fq) then 0 else coalesce((st->>'ship_fee')::int,0) end;tot:=sub-pd+sh;rf:='MB-'||upper(substr(md5(random()::text),1,6));
 if uid is not null and on_ then ea:=floor(tot/100.0)*coalesce((lo->>'earn_per_100da')::int,1);update profiles set points=points-pu+ea where id=uid;end if;
 insert into orders(ref,user_id,customer,items,subtotal,discount,points_used,ship,total,points_earned) values(rf,uid,p_customer,lines,sub,pd,pu,sh,tot,ea);
 return jsonb_build_object('ref',rf,'total',tot,'earned',ea);
end$$;

-- Annulation : retire exactement les points gagnés sur la commande (anciennes commandes : recalcul comme avant)
create or replace function set_order_status(oid bigint,st text) returns void language plpgsql security definer set search_path=public as $$
declare o orders;lo jsonb;ea int;
begin
 if not is_admin() then raise exception 'interdit';end if;
 if st not in ('nouvelle','confirmée','expédiée','livrée','annulée') then raise exception 'Statut invalide';end if;
 select * into o from orders where id=oid;if not found then raise exception 'Commande introuvable';end if;
 if o.status='annulée' then raise exception 'Commande déjà annulée';end if;
 if st='annulée' and o.user_id is not null then
  select value into lo from settings where key='loyalty';
  ea:=coalesce(o.points_earned,case when coalesce((lo->>'enabled')::bool,false) then floor(o.total/100.0)*coalesce((lo->>'earn_per_100da')::int,1) else 0 end);
  update profiles set points=greatest(0,points+o.points_used-ea) where id=o.user_id;
 end if;
 update orders set status=st where id=oid;
end$$;

-- Profil du parfum (jauges sur la fiche produit) : tenue 1-5, sillage 1-5, saisons, moment 0 (jour) à 100 (soir)
alter table products add column if not exists profile jsonb not null default '{}';

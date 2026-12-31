-- Apply only to the dedicated printing-trial manager registry, not the original shop.
BEGIN;
create schema provider;

create table provider.tenants (
 slug text primary key check(slug ~ '^shop-[a-f0-9]{20}$'),
 db_name text not null unique check(db_name ~ '^shop_[a-f0-9]{20}$'),
 request_id uuid not null unique,
 name text not null check(length(name) between 1 and 100),
 admin_email text not null,
 pricing_mode text not null check(pricing_mode in('custom','uniform')),
 primary_price numeric(12,2) check(primary_price>0),
 prep_price numeric(12,2) check(prep_price>0),
 wire_price numeric(12,2) check(wire_price>=0),
 supplement_price numeric(12,2) check(supplement_price>=0),
 status text not null default 'provisioning' check(status in('provisioning','active','paused','failed')),
 subscription_kind text not null default 'trial' check(subscription_kind in('trial','monthly')),
 monthly_fee numeric(12,2) check(monthly_fee>=0),
 trial_days integer not null check(trial_days between 1 and 90),
 expires_at timestamptz not null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(pricing_mode<>'uniform' or (primary_price is not null and prep_price is not null))
);

create function provider.reserve(p jsonb) returns jsonb language plpgsql set search_path=pg_catalog,provider as $f$
declare r provider.tenants%rowtype;
begin
 perform pg_advisory_xact_lock(73034901);
 select * into r from provider.tenants where request_id=(p->>'request_id')::uuid;
 if found then return jsonb_build_object('duplicate',true,'slug',r.slug,'status',r.status);end if;
 if (select count(*) from provider.tenants)>=12 then raise exception 'TRIAL_LIMIT';end if;
 insert into provider.tenants(slug,db_name,request_id,name,admin_email,pricing_mode,primary_price,prep_price,wire_price,supplement_price,monthly_fee,trial_days,expires_at)
 values(p->>'slug',p->>'db_name',(p->>'request_id')::uuid,p->>'name',p->>'admin_email',p->>'pricing_mode',(p->>'primary_price')::numeric,(p->>'prep_price')::numeric,(p->>'wire_price')::numeric,(p->>'supplement_price')::numeric,(p->>'monthly_fee')::numeric,(p->>'trial_days')::integer,now()+make_interval(days=>(p->>'trial_days')::integer))
 returning * into r;
 return to_jsonb(r);
end$f$;

revoke all on schema provider from public;

revoke all on all tables in schema provider from public;

revoke execute on all functions in schema provider from public;
COMMIT;

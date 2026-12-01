-- Descontos programados por banca (com parcelas)
-- Rodar uma vez no SQL Editor do Supabase.
create table if not exists descontos_programados (
  id uuid primary key default gen_random_uuid(),
  banca_id uuid not null references bancas(id) on delete cascade,
  nome text not null check (length(trim(nome)) > 0),
  descricao text,
  valor_total numeric(12,2) not null check (valor_total > 0),
  parcelas int not null default 1 check (parcelas >= 1),
  inicio date not null,                 -- primeiro fechamento em que entra
  ativo boolean not null default true,
  criado_em timestamptz not null default now(),
  criado_por uuid default auth.uid()
);
alter table ajustes add column if not exists desconto_id uuid references descontos_programados(id) on delete set null;
alter table ajustes add column if not exists parcela int;
create index if not exists ajustes_desconto on ajustes(desconto_id);

alter table descontos_programados enable row level security;
drop policy if exists gestor_total on descontos_programados;
create policy gestor_total on descontos_programados for all to authenticated using (eh_gestor()) with check (eh_gestor());
grant select, insert, update, delete on descontos_programados to authenticated;

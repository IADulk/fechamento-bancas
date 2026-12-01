-- =====================================================================
-- FECHAMENTO DE BANCAS — Dulk
-- Banco de dados do app (Supabase / PostgreSQL)
--
-- Como usar: no painel do Supabase, abra "SQL Editor" > "New query",
-- cole este arquivo inteiro e clique em "Run". Pode rodar de novo sem
-- perder dados (os comandos são idempotentes).
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- 1. Perfis de acesso
--    admin       = acesso total (inclui gestão de usuários)
--    financeiro  = acesso total ao fechamento, cadastros e preços
--    producao    = só envia as planilhas de baixa das bancas
-- ---------------------------------------------------------------------
create table if not exists perfis (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  nome text,
  papel text not null default 'producao' check (papel in ('admin','financeiro','producao')),
  criado_em timestamptz not null default now()
);

-- Cria o perfil automaticamente quando um usuário é cadastrado no Auth.
-- Todo usuário novo começa como "producao" (menor acesso); o admin muda
-- o papel na tela Usuários do app.
create or replace function criar_perfil() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into perfis (id, email, nome)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'nome', split_part(new.email,'@',1)))
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists ao_criar_usuario on auth.users;
create trigger ao_criar_usuario after insert on auth.users
  for each row execute function criar_perfil();

create or replace function meu_papel() returns text
language sql stable security definer set search_path = public as $$
  select papel from perfis where id = auth.uid()
$$;

create or replace function eh_gestor() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select papel in ('admin','financeiro') from perfis where id = auth.uid()), false)
$$;

-- ---------------------------------------------------------------------
-- 2. Cadastros (base mestra)
-- ---------------------------------------------------------------------
create table if not exists bancas (
  id uuid primary key default gen_random_uuid(),
  numero int,
  nome text not null unique,          -- nome padrão
  pix text,
  favorecido text,
  observacao text,
  ativa boolean not null default true,
  criado_em timestamptz not null default now()
);

-- Cada grafia que já apareceu no NomeBanca dos brutos.
-- O app compara sem diferenciar maiúsculas, acentos e espaços extras.
create table if not exists banca_apelidos (
  id uuid primary key default gen_random_uuid(),
  banca_id uuid not null references bancas(id) on delete cascade,
  apelido text not null,
  apelido_norm text not null unique
);

create table if not exists produtos (
  id uuid primary key default gen_random_uuid(),
  codigo text not null,
  descricao text not null,
  chave text not null unique,          -- CODIGO|DESCRICAO normalizados
  criado_em timestamptz not null default now()
);

-- Preço combinado por banca e produto, com data de início.
-- Vale o registro mais recente com vigencia_inicio <= data do fechamento.
create table if not exists precos (
  id uuid primary key default gen_random_uuid(),
  banca_id uuid not null references bancas(id) on delete cascade,
  produto_id uuid not null references produtos(id) on delete cascade,
  preco numeric(12,2) not null check (preco >= 0),
  vigencia_inicio date not null,
  criado_em timestamptz not null default now(),
  criado_por uuid default auth.uid(),
  unique (banca_id, produto_id, vigencia_inicio)
);

-- Preço por faixa de quantidade, avaliada por lançamento (não pela soma).
-- Tem prioridade sobre a tabela de preços.
create table if not exists regras_qtd (
  id uuid primary key default gen_random_uuid(),
  banca_id uuid not null references bancas(id) on delete cascade,
  codigo text not null,
  qtd_min numeric not null,
  qtd_max numeric not null default 999999,
  preco numeric(12,2) not null,
  vigencia_inicio date not null,
  observacao text
);

-- ---------------------------------------------------------------------
-- 3. Fechamentos
-- ---------------------------------------------------------------------
create table if not exists fechamentos (
  id uuid primary key default gen_random_uuid(),
  data date not null unique,
  status text not null default 'aberto' check (status in ('aberto','aprovado','pago')),
  legado boolean not null default false,       -- importado de planilha antiga
  total_qtd numeric, total_produtos numeric, total_extras numeric,
  total_descontos numeric, total_pagar numeric, -- retrato gravado na aprovação
  observacao text,
  retrato jsonb,                                -- pagamento por banca no momento da aprovação
  criado_em timestamptz not null default now(),
  aprovado_em timestamptz, aprovado_por uuid
);
alter table fechamentos add column if not exists retrato jsonb;

-- Cada planilha de baixa enviada.
create table if not exists arquivos (
  id uuid primary key default gen_random_uuid(),
  fechamento_id uuid not null references fechamentos(id) on delete cascade,
  nome_arquivo text not null,
  banca_id uuid references bancas(id),
  nomes_banca text,                     -- NomeBanca(s) encontrados no arquivo
  linhas int not null default 0,
  pecas numeric not null default 0,
  status text not null default 'ativo' check (status in ('ativo','substituido','descartado')),
  enviado_por uuid default auth.uid(),
  enviado_em timestamptz not null default now()
);

-- Uma linha por linha do bruto. O preço é calculado pelo app
-- (regra > tabela vigente na data do fechamento).
create table if not exists lancamentos (
  id uuid primary key default gen_random_uuid(),
  fechamento_id uuid not null references fechamentos(id) on delete cascade,
  arquivo_id uuid not null references arquivos(id) on delete cascade,
  banca_id uuid references bancas(id),  -- vazio = banca não reconhecida
  data_baixa text, data_os text, codigo_os text, codigo_banca text,
  nome_banca text, codigo_produto text, produto text, servico text,
  quantidade numeric not null default 0,
  preco_registrado numeric(12,4)        -- preço já pago (histórico importado); vazio = calcular
);
alter table lancamentos add column if not exists preco_registrado numeric(12,4);
create index if not exists lanc_fech on lancamentos(fechamento_id);
create index if not exists lanc_os on lancamentos(codigo_os);

-- Extras (somam) e vales/fretes/descontos (descontam). Motivo obrigatório.
create table if not exists ajustes (
  id uuid primary key default gen_random_uuid(),
  fechamento_id uuid not null references fechamentos(id) on delete cascade,
  banca_id uuid not null references bancas(id),
  tipo text not null check (tipo in ('Extra','Desconto','Frete','Vale','Vale-transporte','Adiantamento')),
  valor numeric(12,2) not null check (valor > 0),
  motivo text not null check (length(trim(motivo)) > 0),
  origem text not null default 'Lançado no app',
  criado_em timestamptz not null default now(),
  criado_por uuid default auth.uid()
);

-- Anotações soltas dos brutos ("FRETE 80 REAIS", "VALOR SHORT 5,70")
-- e pendências registradas à mão.
create table if not exists anotacoes (
  id uuid primary key default gen_random_uuid(),
  fechamento_id uuid not null references fechamentos(id) on delete cascade,
  arquivo_id uuid references arquivos(id) on delete cascade,
  banca_id uuid references bancas(id),
  texto text not null,
  situacao text not null default 'aguardando' check (situacao in ('aguardando','aplicado','descartado')),
  resposta text,
  criado_em timestamptz not null default now(),
  criado_por uuid default auth.uid()
);

-- Avisos amarelos marcados como conferidos (duplicidade, fração etc.).
create table if not exists conferencias (
  id uuid primary key default gen_random_uuid(),
  fechamento_id uuid not null references fechamentos(id) on delete cascade,
  chave text not null,
  conferido_por uuid default auth.uid(),
  conferido_em timestamptz not null default now(),
  unique (fechamento_id, chave)
);

create table if not exists pagamentos (
  id uuid primary key default gen_random_uuid(),
  fechamento_id uuid not null references fechamentos(id) on delete cascade,
  banca_id uuid not null references bancas(id),
  valor numeric(12,2),
  pago_em timestamptz not null default now(),
  pago_por uuid default auth.uid(),
  unique (fechamento_id, banca_id)
);

-- ---------------------------------------------------------------------
-- 4. Reconhecimento de banca para a produção
--    A produção não enxerga PIX nem preços: ela só consulta esta função.
-- ---------------------------------------------------------------------
create or replace function reconhecer_bancas(nomes text[])
returns table (apelido_norm text, banca_id uuid, banca_nome text)
language sql stable security definer set search_path = public as $$
  select a.apelido_norm, b.id, b.nome
  from banca_apelidos a join bancas b on b.id = a.banca_id
  where auth.uid() is not null and a.apelido_norm = any(nomes)
$$;

-- ---------------------------------------------------------------------
-- 5. Segurança (RLS)
-- ---------------------------------------------------------------------
alter table perfis          enable row level security;
alter table bancas          enable row level security;
alter table banca_apelidos  enable row level security;
alter table produtos        enable row level security;
alter table precos          enable row level security;
alter table regras_qtd      enable row level security;
alter table fechamentos     enable row level security;
alter table arquivos        enable row level security;
alter table lancamentos     enable row level security;
alter table ajustes         enable row level security;
alter table anotacoes       enable row level security;
alter table conferencias    enable row level security;
alter table pagamentos      enable row level security;

-- Perfis: cada um vê o próprio; o admin vê e altera todos.
drop policy if exists perfis_ver on perfis;
create policy perfis_ver on perfis for select to authenticated
  using (id = auth.uid() or meu_papel() = 'admin');
drop policy if exists perfis_admin on perfis;
create policy perfis_admin on perfis for update to authenticated
  using (meu_papel() = 'admin') with check (meu_papel() = 'admin');

-- Admin e financeiro: acesso total às tabelas do processo.
do $$
declare t text;
begin
  foreach t in array array['bancas','banca_apelidos','produtos','precos','regras_qtd',
    'fechamentos','arquivos','lancamentos','ajustes','anotacoes','conferencias','pagamentos']
  loop
    execute format('drop policy if exists gestor_total on %I', t);
    execute format('create policy gestor_total on %I for all to authenticated using (eh_gestor()) with check (eh_gestor())', t);
  end loop;
end $$;

-- Produção: vê só fechamentos abertos e os arquivos que ela mesma enviou;
-- insere arquivos, linhas e anotações apenas em fechamento aberto.
drop policy if exists prod_ver_fech on fechamentos;
create policy prod_ver_fech on fechamentos for select to authenticated
  using (meu_papel() = 'producao' and status = 'aberto');

drop policy if exists prod_ver_arq on arquivos;
create policy prod_ver_arq on arquivos for select to authenticated
  using (meu_papel() = 'producao' and enviado_por = auth.uid());

drop policy if exists prod_enviar_arq on arquivos;
create policy prod_enviar_arq on arquivos for insert to authenticated
  with check (meu_papel() = 'producao' and enviado_por = auth.uid()
    and exists (select 1 from fechamentos f where f.id = fechamento_id and f.status = 'aberto'));

drop policy if exists prod_enviar_lanc on lancamentos;
create policy prod_enviar_lanc on lancamentos for insert to authenticated
  with check (meu_papel() = 'producao'
    and exists (select 1 from arquivos a join fechamentos f on f.id = a.fechamento_id
                where a.id = arquivo_id and a.enviado_por = auth.uid() and f.status = 'aberto'));

drop policy if exists prod_enviar_anot on anotacoes;
create policy prod_enviar_anot on anotacoes for insert to authenticated
  with check (meu_papel() = 'producao'
    and exists (select 1 from arquivos a join fechamentos f on f.id = a.fechamento_id
                where a.id = arquivo_id and a.enviado_por = auth.uid() and f.status = 'aberto'));

-- Descontos programados por banca (com parcelas)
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

-- Permissões de acesso às tabelas para usuários logados.
-- (Projetos novos do Supabase não liberam isso automaticamente.)
-- Quem pode ver/alterar cada linha continua decidido pelas regras acima.
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant execute on all functions in schema public to authenticated;
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated;
alter default privileges in schema public grant execute on functions to authenticated;

-- ---------------------------------------------------------------------
-- 6. Histórico dos fechamentos anteriores (totais da planilha atual)
--    Fica só como referência na tela Histórico.
-- ---------------------------------------------------------------------
insert into fechamentos (data, status, legado, total_qtd, total_produtos, total_extras, total_descontos, total_pagar, observacao) values
  ('2026-08-25','pago',true,12812,80699.00,0,7954.00,74155.00,'Regra por quantidade do Carlos criada'),
  ('2026-09-10','pago',true,16686,84317.20,0,9979.00,75748.20,'8 bancas novas; Claudia M. Santo volta'),
  ('2026-09-25','pago',true,19209,105523.50,1410.00,6171.00,100762.20,'Jenifer volta; Stefane nova'),
  ('2026-10-09','pago',true,16057,101834.70,5344.00,5350.00,101828.70,'Daiane nova; Mina volta'),
  ('2026-10-26','pago',true,21657,108234.55,1622.10,8695.00,101161.65,'Danilo e Val novos'),
  ('2026-11-10','pago',true,18642,120811.35,1582.10,10890.90,111502.55,'25 brutos; cód. 58 entra na regra do Carlos'),
  ('2026-11-25','pago',true,26055.3,115820.00,1632.00,9241.67,108210.33,'10 rodadas; Carlos 6+ passa a R$ 12')
on conflict (data) do nothing;

-- Pendências que ficaram em aberto no fechamento de 25/11/2026
-- (aparecem no painel "De quinzenas anteriores" até serem resolvidas).
insert into anotacoes (fechamento_id, texto, criado_por)
select f.id, t.texto, null
from fechamentos f,
  (values
    ('Kauã Corte — OS 2672 (2.371 pç) lançada como corte corta-vento a R$ 1,00 com código provisório 190: falta o código correto'),
    ('Elisangela — OS 2671 com 61,3 pç (era 62): confirmar quantidade'),
    ('Abda, Carlos (2), Denise, Giovana (2), Regina (2) — 8 pares de linhas idênticas no mesmo bruto, lançadas as duas: confirmar se não é duplicidade'),
    ('Claudia M. Santo — OS 2184 cód. 11: analista mudou 33 → 35 numa cópia; mantido 33: confirmar'),
    ('Claudia M. Santo (10/11) — bruto de 17 linhas / 2.628 pç fora do Detalhamento; confirmar cód. 21 = 6,00, 256 = 0,70 e os dois preços do 257 (1,50 / 0,50)'),
    ('Carlos (10/11) — OS 2214 cód. 58: quantidade alterada de 32 para 31: conferir com o bruto'),
    ('Fabiana — anotação "masculino 6,50"; Tabela 6,00: qual vale?'),
    ('Giovana — anotação "masc 6,00"; Tabela 5,80: qual vale?'),
    ('Igor Corte (09/10) — R$ 1.188 digitado vs R$ 594 calculado: explicar a diferença'),
    ('Marco Aurélio — OS 1313: código 95 ou 75?'),
    ('Mina — cód. 97 sem preço'),
    ('Luan — sem PIX desde 10/09/2026; anotação de 6,50 no cód. 10 não confirmada'),
    ('Vários — descontos sem descrição (Guilherme, João Pratápolis, Marinês, Eliana, Abda, Carlos, Igor Costura, Jenifer, 25/08, 10/11 e 25/11): informar o motivo'),
    ('Tabela — produto 37 DTF short Hello Kitty sem nenhum preço')
  ) as t(texto)
where f.data = '2026-11-25'
  and not exists (select 1 from anotacoes a where a.fechamento_id = f.id and a.texto = t.texto);

-- ---------------------------------------------------------------------
-- 7. PRIMEIRO ADMINISTRADOR
--    Depois de criar seu usuário em Authentication > Users, rode
--    (trocando o e-mail):
--
--    update perfis set papel = 'admin' where email = 'seu@email.com';
-- ---------------------------------------------------------------------

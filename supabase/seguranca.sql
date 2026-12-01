-- Reforço de segurança. Rodar uma vez no SQL Editor do Supabase.
-- Quem não fez login (papel "anon") não acessa nenhuma tabela nem função.

revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke execute on all functions in schema public from anon, public;
grant execute on all functions in schema public to authenticated;
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke execute on functions from anon, public;

-- Conferência: todas as tabelas devem aparecer com rls = true
select tablename, rowsecurity as rls from pg_tables where schemaname = 'public' order by 1;

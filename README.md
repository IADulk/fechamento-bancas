# Fechamento de Bancas — Dulk

App web para o fechamento quinzenal e o pagamento das bancas terceirizadas. Os dados ficam no Supabase, e o app é uma página estática publicada no GitHub Pages, que pode ser instalada como aplicativo no Chrome ou no Edge.

## Arquivos

| Arquivo | Para que serve |
| --- | --- |
| `index.html` | O app inteiro |
| `manifest.webmanifest`, `sw.js`, `icon-*.png` | Permitem instalar como aplicativo (nome, ícone, janela própria) |
| `supabase/schema.sql` | Cria o banco no Supabase (rodar uma vez no SQL Editor) |
| `supabase/descontos.sql`, `supabase/seguranca.sql` | Atualizações do banco (rodar uma vez cada) |
| `.github/workflows/publicar.yml` | Publica o app no Pages e monta o `config.js` com os segredos |
| `config.example.js` | Modelo para testar no seu computador |
| `.nojekyll` | Faz o GitHub Pages publicar os arquivos como estão |

## 1. Preparar o Supabase

1. Crie um projeto em supabase.com (região São Paulo).
2. Em **SQL Editor › New query**, cole o conteúdo de `supabase/schema.sql` e clique em **Run**.
3. Em **Authentication › Sign In / Providers**, desligue **Allow new users to sign up**.
4. Em **Authentication › Users › Add user**, crie seu usuário (marque **Auto Confirm User**) e depois rode:
   ```sql
   update perfis set papel = 'admin' where email = 'seu@email.com';
   ```
5. Crie os usuários da analista e da produção do mesmo jeito. Todo usuário novo entra como Produção, e você ajusta o perfil na tela **Usuários** do app.

## 2. Publicar no GitHub Pages (com a conexão guardada nos segredos)

A URL e a chave do Supabase **não ficam no código**. Elas ficam guardadas como segredos do repositório, e o GitHub monta o `config.js` na hora de publicar.

1. Crie o repositório (por exemplo, `fechamento-bancas`) e envie todos os arquivos desta pasta, **inclusive a pasta `.github`**.
   - Pelo site, **Upload files** não mostra pastas que começam com ponto. Arraste a pasta inteira ou use o git:
   ```bash
   git init
   git add .
   git commit -m "Fechamento de Bancas"
   git branch -M main
   git remote add origin https://github.com/SEU-USUARIO/fechamento-bancas.git
   git push -u origin main
   ```
2. No Supabase, em **Project Settings › Data API**, copie a **Project URL**. Em **Project Settings › API Keys › Legacy API Keys**, copie a chave **anon public**.
3. No GitHub, abra **Settings › Secrets and variables › Actions › New repository secret** e crie dois segredos:
   - `SUPABASE_URL`, com a Project URL;
   - `SUPABASE_ANON_KEY`, com a chave anon public.
4. Em **Settings › Pages**, no campo **Source**, escolha **GitHub Actions**.
5. Na aba **Actions**, abra **Publicar app** e clique em **Run workflow**. Depois disso, cada envio para a branch `main` republica o app sozinho.
6. O app fica em `https://SEU-USUARIO.github.io/fechamento-bancas/`.

A publicação recusa a chave `service_role` e as chaves secretas, que nunca podem ir para o app.

### Testar no seu computador
Copie `config.example.js` como `config.js`, na mesma pasta, preencha os dois valores e abra o `index.html`. O `config.js` está no `.gitignore` e não vai para o GitHub.

### O que fica protegido e o que não fica
- A chave **anon** chega ao navegador de quem abre o app. É assim em qualquer app web que fala direto com o Supabase, e ela foi feita para isso. Com os segredos, ela sai do código e do histórico do repositório, mas quem abrir o app ainda consegue vê-la nas ferramentas do navegador.
- **O que protege os dados é o banco:** o login, o cadastro aberto desligado e as regras de segurança (RLS) de cada tabela. Sem login, a chave anon não lê nem grava nada. Rode também o `supabase/seguranca.sql`, que tira qualquer acesso de quem não fez login.
- **Nunca envie para o repositório** arquivos com dados reais (planilhas, PIX, o `importar_historico.sql`): o repositório é público.

## 3. Instalar como aplicativo

No Chrome ou no Edge, abra o endereço do app e clique no ícone de instalar na barra de endereço (ou vá em **Menu › Transmitir, salvar e compartilhar › Instalar página como app**). O app ganha ícone na área de trabalho e abre na própria janela. Faça isso em cada computador que vai usar.

## 4. Primeiro uso

1. Entre como administrador e abra **Importar**. Escolha o último `TABELA_PRECOS_BANCAS_25-11-2026.xlsx`, confira as contagens e clique em **Importar agora**.
2. Em **Bancas**, confira os PIX e os apelidos.
3. Em **Fechamento**, crie o fechamento de 10/12/2026 e envie os brutos (ou peça para a produção enviar).

## Atualizar o app

Substitua o `index.html` no repositório: não precisa mais preencher nada nele. O GitHub publica sozinho em cerca de um minuto. Se uma mudança no banco for necessária, ela vem num arquivo `.sql` separado para rodar no SQL Editor.

## Regras de cálculo

- O preço de cada lançamento segue esta ordem: **regra por quantidade** (faixa da quantidade daquele lançamento), depois a **tabela de preços** (Código + Produto × banca). Se nenhuma tiver preço, o lançamento fica **sem preço**, e o app nunca presume um valor.
- Os preços têm **data de vigência**. Mudar um preço não altera os fechamentos anteriores.
- **A pagar = Produtos + Extras − (Descontos, Vales, Fretes, Adiantamentos)**. Todo ajuste exige um motivo.
- Para aprovar, nenhuma pendência vermelha pode estar aberta: banca não reconhecida, item sem preço ou duas planilhas da mesma banca.
- Na aprovação, o app grava um retrato dos valores. Depois disso, o fechamento só muda se o administrador **reabrir**.

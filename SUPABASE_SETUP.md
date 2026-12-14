# Configuração Supabase do UserMods

O app já inicializa o cliente Supabase com a Project URL e a Publishable Key. A chave publicável não é um segredo; a proteção real depende das políticas RLS e das Edge Functions. Nunca coloque a service-role key no APK.

## 1. Criar as tabelas e políticas
1. Abra o projeto no Supabase Dashboard.
2. Entre em SQL Editor -> New query.
3. Copie e execute todo o conteúdo de `supabase/migrations/202612120001_user_mods.sql`.

Isso cria `cc_requests`, habilita RLS e permite que usuários autenticados enviem solicitações e leiam apenas as próprias. Usuários comuns não recebem permissão para alterar status.

## 2. Configurar autenticação
1. Abra Authentication -> Providers -> Email e deixe Email habilitado.
2. Em Authentication -> URL Configuration, configure a URL do app/site se for usar links de confirmação ou recuperação.
3. O app permite cadastro com e-mail e senha (mínimo de 8 caracteres) e login. Se a confirmação de e-mail estiver habilitada, o usuário precisa confirmar antes de entrar.

## 3. Autorizar o proprietário
1. Cadastre primeiro a conta de proprietário pelo próprio app.
2. No Dashboard, abra Authentication -> Users e copie o UUID dessa conta.
3. Abra os detalhes do usuário e edite **App Metadata** (não User Metadata), definindo o JSON:
   `{"role":"owner"}`
4. Salve. Saia e entre novamente no app para atualizar o token.

Não use User Metadata para isso: o usuário pode editar seus próprios metadados. O app só mostra Host+ quando o claim confiável `app_metadata.role` é `owner`.

## 4. Publicar a função de revisão
A função está em `supabase/functions/review-cc-request/index.ts`.
Com Supabase CLI instalado e autenticado:
```sh
supabase link --project-ref hgfegckrukgzrlluoqnp
supabase secrets set SUPABASE_URL=https://hgfegckrukgzrlluoqnp.supabase.co SUPABASE_SERVICE_ROLE_KEY=SUA_SERVICE_ROLE_KEY
supabase functions deploy review-cc-request
```
Pegue a service-role key em Project Settings -> API Keys somente para configurar o secret. Não a envie para o chat, não a adicione ao Git e não a coloque no aplicativo.

## 5. Teste
- Crie uma conta normal e confirme o e-mail se solicitado.
- Envie uma solicitação CC; ela deve aparecer como pending.
- A conta normal só deve ver suas próprias solicitações e não consegue aprovar/rejeitar.
- Depois de atribuir App Metadata ao proprietário e fazer novo login, o painel Host+ deve listar solicitações e permitir aprovar/rejeitar pela Edge Function.

## Limites desta etapa
- O cadastro e a revisão CC usam o Supabase.
- O selo/tag público, atribuição de cargos adicionais e auditoria administrativa ainda não estão implementados.
- O login do Among Us/Starlight é independente do login UserMods e não é validado por este backend.

# Sorteio de fim de ano

Página estática (GitHub Pages) + banco no Supabase. As pessoas abrem o link, informam nome e área e entram na lista. Quando você decidir, abre `.../#admin`, digita a senha e faz o sorteio.

## Configuração (uma vez, ~10 minutos)

1. **Supabase**: crie uma conta em supabase.com e um projeto novo (plano gratuito).
2. No projeto, abra **SQL Editor > New query**, cole o conteúdo de `supabase.sql` e troque `TROQUE_ESTA_SENHA` pela senha do organizador. Clique em **Run**.
3. Em **Project Settings > API**, copie a **Project URL** e a chave **anon public**. Cole no arquivo `config.js`.
4. Faça commit e push. No GitHub: **Settings > Pages > Source: Deploy from a branch > main / (root)**.
5. O link fica em `https://<seu-usuario>.github.io/LinkSorteio/`. Gere o QR code desse endereço.

## Uso

- Participantes: link normal. Quem se inscrever de novo com o mesmo nome corrige os dados anteriores.
- Organizador: `.../LinkSorteio/#admin`. Lista de inscritos, prêmios, áreas, duplicatas e sorteio.
- Duplicatas: ignoradas no sorteio (vale a inscrição mais recente de cada nome, sem diferenciar maiúsculas, acentos e espaços extras). Dá para removê-las antes pelo painel.
- O sorteio roda no servidor com sorteio aleatório e só vira público quando termina a revelação (ou quando você clicar em "Publicar resultado").

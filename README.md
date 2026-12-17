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
- Áreas: o sorteio é equilibrado. Cada rodada sorteia uma pessoa de cada área (em ordem aleatória) até acabarem os prêmios, e prêmios iguais caem em áreas diferentes. Quem escolhe **Outros** (ou uma área fora da lista) não participa.
- Peso das áreas: por padrão cada área recebe brindes proporcionalmente ao número de inscritos (todo mundo com a mesma chance). Em `#admin` > Configurações > Peso de cada área dá para desmarcar o padrão e definir pesos próprios (peso 0 tira a área do sorteio).
- Preferências: o formulário tem perguntas opcionais (ex.: "Você curte música?"). Quem marca ganha mais chance nos brindes ligados à pergunta (padrão: 4 vezes). Perguntas, brindes ligados e peso são editáveis em `#admin` > Configurações. A preferência só aumenta a chance, não garante nada, e o equilíbrio entre áreas continua valendo.
- O sorteio roda no servidor com sorteio aleatório e só vira público quando termina a revelação (ou quando você clicar em "Publicar resultado").

## Atualizações do banco

Se você já criou o banco antes, rode `atualizar_sorteio_equilibrado.sql` no SQL Editor para ativar o sorteio equilibrado e a regra do "Outros". Instalações novas usam só o `supabase.sql`, que já inclui tudo.

Para ativar as perguntas de preferência num banco já existente, rode `atualizar_preferencias.sql` (pode rodar mais de uma vez).

Para incluir novas áreas num banco já existente, rode `atualizar_areas.sql` (ou edite a lista em `#admin` > Configurações > Áreas).

Para ativar os pesos por área (e as preferências) num banco já existente, rode `atualizar_pesos_areas.sql`. Ele substitui `atualizar_preferencias.sql`, que agora tem o mesmo conteúdo.

Para trocar a lista de brindes e as perguntas num banco já existente, rode `atualizar_brindes.sql` (22 brindes e 7 perguntas). Também dá para editar tudo em `#admin` > Configurações. Os nomes dos brindes nas perguntas precisam ser iguais aos da lista de brindes.

## Votação do dia do futebol

- Página: `futebol.html` (link: `https://igoroliosi.github.io/LinkSorteio/futebol.html`), painel em `futebol.html#admin` com a mesma senha do sorteio.
- Para ativar, rode `futebol.sql` no SQL Editor do Supabase (depois do `supabase.sql`) e faça `git add .`, `git commit`, `git push`.
- Cada pessoa informa nome e área e marca todos os horários em que consegue jogar. O mesmo nome conta uma vez (votar de novo troca o voto).
- No painel dá para editar os horários, encerrar a votação, esconder o resultado, remover votos e zerar tudo.
- `qr_futebol.png` é o QR code da votação.

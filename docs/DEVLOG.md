# Diário de desenvolvimento (PT-BR)

Registro do que foi feito, por quê, e como retomar. Atualize a cada sessão.

## Estado atual (2026-12-08)

- **Versão:** 2.0 (`metadata.xml`)
- **Testes do planner:** 10/10 passando (Lua 5.4.6)
- **Testado no jogo:** autoteste rodou no Repentance+ v1.9.7.20 (sala inicial): básico, terreno, lasers, chefes, `MoveSpeed` 0.6 a 2.0, tempestade de balas e até 32 inimigos. Faltam co-op, itens de loja e lasers de chefes.
- **GitHub:** https://github.com/iambot1193/autododge (público, licença MIT)
- **Vídeo:** https://iambot1193.github.io/autododge/ (GitHub Pages, branch `main`, pasta `/docs`)
- **Maior falha conhecida:** creep no chão, que o mod não vê.

## Histórico

### v1.0 — vetores de repulsão (versão original)
`main.lua` somava um vetor de fuga por ameaça (projétil, laser, efeito,
inimigo, célula do grid) e convertia a soma em input.

Problemas encontrados na análise:
1. Perto de parede, sem ameaça nenhuma, o mod empurrava o player (peso do grid 0.2 > limite 0.15).
2. Toggle `X` lido em `MC_POST_UPDATE` (30Hz) perdia toques.
3. `entity.State` lido em `Entity`, não em `EntityNPC` — ramo de pulo/pisão nunca disparava.
4. Ameaças de lados opostos se cancelavam: player parado no meio.
5. Override total do movimento: jogador perdia controle.
6. Lasers do próprio jogador contavam como ameaça; inimigos amigáveis também.

### v2.0 — planner por amostragem (sessão 1)
Decisão: reescrever o núcleo em vez de remendar, porque 1, 4 e a entrada
acidental em portas são limites do modelo de soma, não bugs pontuais.

Feito:
- `planner.lua` puro (sem API do jogo) → testável fora do Isaac.
- 16 direções + parado + intenção do jogador, simuladas por 15 frames.
- Custo = perigo + terreno + zona proibida + desvio da intenção.
- Só assume o controle se o caminho do jogador é perigoso; histerese + hold.
- Checagem de "cauda": evita fugir na mesma linha da bala (bug achado ao revisar os testes).
- Zonas proibidas: portas, alçapões, feixe de luz, pedestais, itens de loja.
- Voo: ignora pedra/buraco, não parede.
- Co-op via `ControllerIndex` e estado por player.
- Toggle no render; overlay de debug no `V`.
- Docs: `README.md`, `docs/ARCHITECTURE.md`, `docs/TESTING.md`, `TODO.md`.

### Sessão 2 (2026-12-07) — conferência da API sem abrir o jogo
Constantes do `main.lua` comparadas com `resources/scripts/enums.lua` do jogo;
métodos comparados com o uso em outros mods instalados.

- Corrigido: `player:CanFly()` → `player.CanFly` (é campo; a chamada daria erro em todo update com o mod ligado).
- Corrigido: `GridEntityType.GRIDENTITY_TRAPDOOR` → `GRID_TRAPDOOR` (era `nil`; alçapões nunca viravam zona proibida).
- Confirmados: demais constantes, `IsShopItem`, `RenderScaledText`.
- Sem uso em outros mods para comparar: `GetEndPoint`, `GetGridCollisionAtPos`, `IsPositionInRoom`, `include`.
- Jogo instalado usa a pasta `Repentance+`; caminhos do `TESTING.md` corrigidos.

### Sessão 2 — autoteste no jogo (`selftest.lua`)
Anda de parede a parede medindo velocidade e roda cada cenário (15 s) com o mod ON e OFF.
Ativar: `AUTOTEST = true` no `main.lua` e iniciar uma run (ele assume o controle do player). Resultado: linhas `[AutoDodge] TEST` no `log.txt`.

Achados:
- Player anda ~2x o `Velocity` por update; projéteis e NPCs, ~1x. Velocidade máxima real: 8.7 px/update.
- Monstro no ar fica com `ENTCOLL_NONE` e era descartado; agora conta nos estados MOVE, JUMP e STOMP.

Ajuste (acertos somados, 5 rodadas de 15 s por cenário, mod ON):

| `SPEED_SCALE` / `switchWeight` | Dois Pooters | Pooter andando | Gaper | Inversões no Gaper (média) |
|---|---|---|---|---|
| 8.7 / 0 | 2 | 3 | 3 | 23 |
| 8.7 / 0.1 | 1 | 2 | 0 | 0 |
| 8.7 / 0.3 | 0 | 5 | 0 | 0 |
| **4.5 / 0.3** (escolhido) | 0 | 0 | 0 | 2 |

- `switchWeight` (novo): custo por inverter um desvio em andamento. Remove quase todo o tremor.
- Usar a velocidade real (8.7) piorou. Hipótese: o planner não modela aceleração e conta com uma velocidade que o player ainda não tem. Não subir sem modelar inércia.
- As repetições do Gaper saem quase idênticas, então valem menos que 5 amostras independentes.

Regressão final (1 rodada de 15 s cada), acertos ON / OFF: Pooter 0/10, dois Pooters 0/11, Pooter andando 0/5, Gaper 0/14, Monstro 0/6.

Comparar ajustes: além de `AUTOTEST`, pôr `MODE = "tune"` no `selftest.lua` e editar `TUNE`.

### Sessão 2 — cenários extras (`MODE = "extra"`)
15 s por rodada; ON 3 vezes, OFF 1 vez. "Sem proteção" = mod ON com `forbiddenCost = 0`.

| Cenário | Acertos ON | Acertos OFF | Observação |
|---------|-----------|-------------|------------|
| Laser (Vis) | 0, 0, 0 (antes: 2 a 3 por rodada) | 10 | |
| Alçapão | 0, 0, 0 | 9 | Chegou a menos de 25 px: 0/3 com proteção, 2/3 sem |
| Item | 0, 0, 0 | 9 | Pegou o item: 0/3 com proteção, 2/3 sem |
| Buracos | 0, 0, 0 | 11 | Fileira de buracos de um lado |
| Buracos com voo | 0, 0, 0 | 10 | Passou por cima dos buracos nas 3 |

- Vis: `STATE_ATTACK2` com a direção em `V1` começa ~28 updates antes do laser. Agora isso já conta como ameaça. Outros inimigos de laser: ver sessão 3.
- Buraco criado por `Isaac.GridSpawn` nasce com colisão 0; o autoteste define `CollisionClass` e confere a contagem (`pits=`).

### Sessão 3 (2026-12-08) — outros lasers (`MODE = "lasers"`)
Acertos por rodada de 15 s:

| Inimigo | ON antes (1 rodada) | ON depois (3 rodadas) | OFF | Aviso |
|---------|---------------------|-----------------------|-----|-------|
| Double Vis | 2 | 0, 0, 0 | 10 | `STATE_ATTACK2`, `V1` e o oposto, 30 updates |
| Scarred Double Vis | 3 | 2, 0, 0 | 10 | Igual, com 4 feixes em cruz |
| Brimstone Head | 1 | 0, 0, 0 | 5 | `STATE_ATTACK`, direção na animação (`ShootLeft`...), 27 updates |
| Vis Versa | 4 | 6, 6, 4 (regra removida) | 8 | Igual ao Vis |
| Vis Fatty | 2 | 4, 1, 2 (nada mudou) | 13 | Não atira laser |

- Vis Versa: o feixe sai na direção de `V1`, mas acerta o player mesmo longe da linha reta. Hipótese, não confirmada: feixe teleguiado. Próximo passo: ler os pontos reais do laser (`EntityLaser:GetSamples`).
- Vis Fatty: 5 dos 7 acertos vieram do efeito 1000.22 (creep), que o mod ainda não vê; os outros 2, do contato com 886.1.
- Regressão depois da mudança: 0 acertos com o mod ON nos modos `basic` e `extra`.

### Sessão 3 — teste extremo (`MODE = "extreme"`)
Acertos em 15 s; ON 3 vezes, OFF 1 vez.

| Cenário | ON | OFF |
|---------|----|-----|
| 6 Pooters | 1, 0, 0 | 4* |
| 6 Pooters, `MoveSpeed` 0.6 | 0, 0, 0 | 3 |
| 6 Pooters, `MoveSpeed` 2.0 | 0, 0, 0 | 4* |
| 5 Gapers | 2, 0, 0 | 1* |
| Grupo misto, andando | 1, 1, 3 | 5 |
| Dois Monstros | 0, 1, 0 | 7* |
| Monstro II | 2, 3, 1 | 9 |
| Bloat | 9, 2, 2 | 9 |
| Duke of Flies | 0, 0, 0 | 3 |
| Porta aberta | 0, 0, 0 | 2 |

\* O player saiu da sala no meio da rodada; não serve bem de comparação.

- Bloat: 11 dos 13 acertos vieram do creep (efeito 1000.22), que o mod não vê.
- Monstro II: em 4 dos 6 acertos o mod não via perigo. Suspeita, não confirmada: o laser dele.
- Porta: não saiu da sala com a proteção nem sem ela, então o cenário não prova que a proteção funciona.

### Sessão 3 — balas disparadas pelo teste (`MODE = "impossible"`)
Mesma semente para ON e OFF, 3 sementes, invencibilidade após o dano cancelada. Tabela no `README.md`.
Sem lentidão, com até 115 ameaças na tela. OFF é player parado; nenhum humano foi testado.

### Sessão 3 — escada de inimigos (`MODE = "limit"`)
Player no meio, cercado. Invencibilidade normal, que limita OFF a ~13 acertos em 15 s. "6+" = rodadas ON (de 3) com 6 ou mais acertos (3 corações).

| Inimigos | Pooters ON | OFF | 6+ | Misto ON | OFF | 6+ |
|----------|-----------|-----|----|----------|-----|----|
| 4 | 0, 0, 0 | 12 | 0 | 1, 1, 2 | 6* | 0 |
| 8 | 0, 0, 0 | 12 | 0 | 4, 2, 0 | 11 | 0 |
| 12 | 1, 0, 0 | 12 | 0 | 1, 2, 2 | 11 | 0 |
| 16 | 0, 5, 1 | 12 | 0 | 2, 5, 1 | 12 | 0 |
| 24 | 7, 4, 5 | 12 | 1 | 5, 3, 2 | 12 | 0 |
| 32 | 5, 7, 4 | 13 | 1 | 3, 4, 5 | 13 | 0 |

- Misto = Pooter, Pooter, Gaper, Double Vis, repetindo. \* = saiu da sala.
- Só Pooters: quase limpo até 12 (1 acerto em 9 rodadas); a partir de 24, acerto em toda rodada.

### Vídeo (`MODE = "demo"`)
`reflex`, `rings`, `storm-60` e `hell`, 10 s OFF e 10 s ON, semente 1, com legenda e sem overlay.
Gravado com `ffmpeg` (`gdigrab`, só a janela do jogo). Arquivos em `docs/media/`.

- Publicada a segunda tomada. Na primeira, o empurrão das balas jogava o player OFF pela porta (8 vezes em `reflex`) e a barra do chefe cobria a legenda; agora as portas fecham e o player começa perto do centro.
- Acertos ON / OFF, tomada 1: `reflex` 3/29, `rings` 3/26, `storm-60` 5/10, `hell` 7/55. Tomada 2: 0/35, 3/34, 6/45, 12/48 (`storm-60` OFF ainda saiu da sala 2 vezes).
- `demo.gif`: 7,5 s de `storm-60` da tomada 2, OFF e ON lado a lado. No fim do GIF, 44 acertos OFF e 4 ON.
- Como regravar: `docs/TESTING.md`, seção "Gravar o vídeo".

### Publicação
- Os commits usam o email `noreply` do GitHub. Manter assim: `git config user.email` neste repositório.
- O GitHub não toca o `.mp4` do repositório na própria página, só oferece download. Por isso `docs/index.html`, servido pelo GitHub Pages, tem o player, e o README aponta para ele.
- Player dentro do README só funciona com arquivo enviado pelo editor do site do GitHub. Não foi feito; o GIF cobre esse papel.
- Todo push na `main` atualiza o site. Tudo em `docs/` fica público nele.

## Verificado vs. não verificado

| Item | Status |
|------|--------|
| Lógica do planner (10 cenários) | Verificado por testes |
| Sintaxe do `main.lua` | Verificado (`loadfile`) |
| Constantes (enums) do `main.lua`, `IsShopItem`, `RenderScaledText` | Verificado contra os arquivos do jogo e outros mods (sessão 2) |
| `GetGridCollisionAtPos`, `IsPositionInRoom` | Rodaram no jogo sem erro |
| `GridEntity:GetType`, `GetEndPoint` (lasers) | Verificado no jogo (cenários extras) |
| `SPEED_SCALE = 4.5` | Escolhido por comparação no jogo (velocidade máxima real: 8.7) |
| Valores de `Planner.config` | **Chute razoável** — ajustar com os cenários |
| `include("planner")` carregando o módulo | Verificado no jogo |

## Ambiente

- Lua: `%LOCALAPPDATA%\Programs\Lua\bin\lua.exe` (winget `DEVCOM.Lua`), pode não estar no PATH.
- Testes: `& "$env:LOCALAPPDATA\Programs\Lua\bin\lua.exe" tests/planner_test.lua`
- Jogo: mod deve ser ligado via `mklink /J` na pasta `mods` (ver `docs/TESTING.md`).

## Como retomar

1. Ler `TODO.md` (o que falta) e este arquivo (contexto).
2. Depois de mudar o código: rodar os testes do planner e o autoteste nos modos `basic` e `extra` (`docs/TESTING.md`). Com o mod ON, a última regressão deu 0 acertos nos dois.
3. Para medir uma melhoria: comparar `extreme`, `impossible` e `limit` com as tabelas acima e do `README.md`.
4. Ao fim de cada sessão, adicionar uma entrada em **Histórico** e atualizar **Estado atual**.

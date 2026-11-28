# Diário de desenvolvimento (PT-BR)

Registro do que foi feito, por quê, e como retomar. Atualize a cada sessão.

## Estado atual (2026-11-27)

- **Versão:** 2.0 (`metadata.xml`)
- **Commits:** `d227538` planner + overlay · `d196cf8` docs
- **Testes do planner:** 9/9 passando (Lua 5.4.6)
- **Testado no jogo:** **ainda não.** Próximo passo depende disso.
- **GitHub:** só repo local (branch `main`). Sem remoto, sem licença.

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

## Verificado vs. não verificado

| Item | Status |
|------|--------|
| Lógica do planner (9 cenários) | Verificado por testes |
| Sintaxe do `main.lua` | Verificado (`loadfile`) |
| Nomes da API: `EffectVariant.HEAVEN_LIGHT_DOOR`, `EntityPickup:IsShopItem`, `LaserVariant.LIGHT_RING`, `Isaac.RenderScaledText`, `GridEntity:GetType` | **Não verificado** — se faltar algum, o mod quebra ao carregar |
| `SPEED_SCALE = 4.5` | **Chute** — calibrar com overlay |
| Valores de `Planner.config` | **Chute razoável** — ajustar com os cenários |
| `include("planner")` carregando o módulo | **Não verificado** no jogo |

## Ambiente

- Lua: `%LOCALAPPDATA%\Programs\Lua\bin\lua.exe` (winget `DEVCOM.Lua`), pode não estar no PATH.
- Testes: `& "$env:LOCALAPPDATA\Programs\Lua\bin\lua.exe" tests/planner_test.lua`
- Jogo: mod deve ser ligado via `mklink /J` na pasta `mods` (ver `docs/TESTING.md`).

## Decisões pendentes (do usuário)

- Licença (sugestão MIT)
- Repo público ou privado
- Autorizar push via `gh`

## Como retomar

1. Ler `TODO.md` (o que falta) e este arquivo (contexto).
2. Se já testou no jogo: colar o relatório do `docs/TESTING.md` e pedir:
   > "continuando o autododge, segue o relatório de teste: ..."
3. Se não testou: seguir `docs/TESTING.md` primeiro.
4. Ao fim de cada sessão, adicionar uma entrada em **Histórico** e atualizar **Estado atual**.

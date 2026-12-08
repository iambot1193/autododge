# Guia de teste no jogo (PT-BR)

Passo a passo pra validar o mod no Isaac. Siga em ordem e anote os resultados
no modelo de relatório do final.

## 1. Preparação (uma vez só)

1. **Ligar o console de debug**
   Com o jogo fechado, abra `Documents\My Games\Binding of Isaac Repentance+\options.ini` e deixe:
   ```
   EnableDebugConsole=1
   ```
2. **Ligar a pasta do projeto na pasta de mods** (já feito nesta máquina, conferido em 2026-12-07; cmd como administrador):
   ```
   mklink /J "<Steam>\steamapps\common\The Binding of Isaac Rebirth\mods\autododge" "D:\dev\Bindingofisaac\autododge"
   ```
   Assim toda alteração no código já vale no jogo, sem copiar arquivos.
3. Abra o jogo, vá em **Mods**, ative **Auto Dodge**, e comece uma run.
4. Se aparecer erro, o detalhe está em
   `Documents\My Games\Binding of Isaac Repentance+\log.txt` (procure por `autododge` ou `Error`).

Comandos úteis no console (abre com `'`):

| Comando | Faz |
|---------|-----|
| `luamod autododge` | Recarrega o mod sem fechar o jogo |
| `debug 3` | Vida infinita (pra observar sem morrer) |
| `spawn <id>` | Cria entidade (ex.: `spawn 14`) |

### Autoteste

Roda sozinho no jogo: `AUTOTEST = true` no `main.lua`, escolha o `MODE` no `selftest.lua` e inicie
uma run que possa perder. Resultado: linhas `[AutoDodge] TEST` no `log.txt`. Volte `AUTOTEST` para `false` depois.

| `MODE` | Testa |
|--------|-------|
| `basic` | Pooter, Gaper, Monstro |
| `extra` | Vis, alçapão, item, buracos |
| `lasers` | Inimigos de laser |
| `extreme` | Grupos, chefes, outras velocidades, porta |
| `impossible` | Balas disparadas pelo teste |
| `limit` | 4 a 32 inimigos em volta do player |
| `demo` | Sequência com legenda, para gravar vídeo |
| `tune` | Compara ajustes do planner |

### Gravar o vídeo

1. Jogo em janela (`Fullscreen=0`) e sem pausar ao perder o foco (`PauseOnFocusLost=0`) no `options.ini`.
2. `AUTOTEST = true` e `MODE = "demo"`; inicie uma run. O primeiro cenário começa uns 8 s depois de `TEST START` no `log.txt`.
3. Assim que aparecer `TEST START`, grave só a janela do jogo, sem minimizar (troque o título pelo da sua versão):
   ```
   ffmpeg -f gdigrab -framerate 60 -draw_mouse 0 -t 89 -i "title=Binding of Isaac: Repentance+ v1.9.7.20" -c:v libx264 -preset ultrafast -crf 12 -pix_fmt yuv420p raw.mp4
   ```
4. Corte o início e converta para 1080p:
   ```
   ffmpeg -ss 8 -i raw.mp4 -vf "fps=30,scale=1920:1080:flags=neighbor" -c:v libx264 -preset slow -crf 28 -pix_fmt yuv420p -map_metadata -1 -movflags +faststart docs/media/demo.mp4
   ```
5. Volte `AUTOTEST`, `MODE` e o `options.ini` ao normal. Atualize os acertos do vídeo no `README.md`.

## 2. Teste de carregamento

- [ ] Mod carrega sem erro no `log.txt`
- [ ] Texto `AutoDodge: OFF` aparece no canto superior esquerdo
- [ ] `X` alterna para `AutoDodge: ON`
- [ ] Com ON, `V` mostra o overlay (números em volta do player)

Se o mod não carregar, quase certamente é um nome da API que não existe nesta
versão. Copie a linha do erro do `log.txt` — é isso que eu preciso.

## 3. Calibração de velocidade

1. Ligue o mod (`X`) e o overlay (`V`), sala vazia.
2. Ande em linha reta por 2–3 segundos.
3. Leia o texto embaixo do player: `idle danger 0.00 vel A/B`
   - `A` = velocidade medida, `B` = velocidade que o mod prevê.
- [ ] Com `MoveSpeed` 1.0, `A` deve ficar perto de 8.7 e `B` em 4.5. A diferença é proposital (ver `DEVLOG.md`): não iguale os dois.

## 4. Cenários

Use `debug 3` antes. Para cada cenário, marque se o comportamento esperado aconteceu.

| # | Como montar | Esperado | OK? |
|---|-------------|----------|-----|
| 1 | Sala vazia, ande livremente | Mod nunca interfere (overlay mostra `idle`) | [ ] |
| 2 | Encoste numa parede sem inimigos | Player fica parado, não é empurrado | [ ] |
| 3 | `spawn 14` (Pooter, atira) e fique parado | Desvia pro lado das balas, não pra trás | [ ] |
| 4 | Pooter atirando, ande na direção da bala | Mod assume e desvia; solta quando seguro | [ ] |
| 5 | Dois Pooters em lados opostos | Desvia mesmo assim (não fica travado no meio) | [ ] |
| 6 | `spawn 10` (Gaper, persegue) | Mantém distância sem tremer | [ ] |
| 7 | `spawn 20` (Monstro, pula) | Sai da área onde ele vai cair | [ ] |
| 8 | Tiros perto de uma **porta aberta** | Não entra na porta sozinho | [ ] |
| 9 | Ande de propósito pra porta (sem tiros) | Entra normalmente | [ ] |
| 10 | Tiros perto de **pedestal de item** ou **item de loja/devil deal** | Não pega o item sozinho | [ ] |
| 11 | Sala com **buracos**, sem voo, sob tiro | Não cai no buraco | [ ] |
| 12 | Mesma sala, com voo (ex.: item de voo) | Pode passar por cima do buraco | [ ] |
| 13 | Inimigo com laser (Brimstone/laser) | Sai da linha do laser | [ ] |
| 14 | Co-op (2 controles), se possível | Cada player desvia sozinho | [ ] |

## 5. O que me mandar

Copie e preencha:

```
Versão do jogo: Repentance / Repentance+
Erros do log.txt: (colar ou "nenhum")
Calibração: vel A = ___ / B = ___
Cenários que falharam: #__, #__
Detalhe de cada falha: (o que aconteceu, print do overlay se possível)
Sensação geral: (muito agressivo? tarde demais? treme?)
```

O print do overlay é o mais valioso: os números mostram por que o mod escolheu
aquela direção, então dá pra ajustar o parâmetro certo.

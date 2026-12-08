# Próximos passos (PT-BR)

Contexto completo e histórico: `docs/DEVLOG.md`.

## Você

1. [ ] Jogar uma run normal com o mod e anotar o que incomodar (`docs/TESTING.md`)

## Código

1. [x] Corrigir nomes da API (`CanFly`, `GRID_TRAPDOOR`)
2. [x] Calibrar `SPEED_SCALE` (4.5, por comparação no jogo) e reduzir o tremor (`switchWeight`)
   - [ ] Opcional: modelar a aceleração do player no planner
3. [ ] Ajustar `Planner.config` conforme as falhas dos cenários
4. [x] Testes extremos, vídeo e publicação no GitHub
5. [ ] Roadmap (ver `README.md`), em ordem:
   - Creep no chão (causou 11 dos 13 acertos do Bloat)
   - Monstro II: descobrir o ataque que o mod não vê (4 dos 6 acertos)
   - Refazer o teste de porta: não saiu da sala nem sem a proteção
   - Trajetórias especiais de projéteis (`ProjectileFlags`) e altura
   - Lasers giratórios/circulares e feixe do Vis Versa (curva?) e chefes com laser
   - Perigos de chão: spikes, fogo
   - i-frames e personagens especiais

## Rodar os testes do planner

Na raiz do projeto (PowerShell):

```
& "$env:LOCALAPPDATA\Programs\Lua\bin\lua.exe" tests/planner_test.lua
```

Todos devem sair `ok`.

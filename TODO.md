# Próximos passos (PT-BR)

Contexto completo e histórico: `docs/DEVLOG.md`.

## Você

1. [ ] Fazer a preparação e rodar o checklist de `docs/TESTING.md`
2. [ ] Mandar o relatório (modelo no final do `docs/TESTING.md`)
3. [ ] Decidir sobre o GitHub:
   - Licença (sugestão: MIT)
   - Repositório público ou privado
   - Liberar o push (eu crio o repo com `gh` se você autorizar)

## Eu (depois do seu relatório)

1. [ ] Corrigir nomes da API que falharem no jogo
2. [ ] Calibrar `SPEED_SCALE` com os valores `vel A/B`
3. [ ] Ajustar `Planner.config` conforme as falhas dos cenários
4. [ ] Roadmap (ver `README.md`), em ordem:
   - Trajetórias especiais de projéteis (`ProjectileFlags`) e altura
   - Lasers giratórios/circulares e aviso de carga
   - Perigos de chão: spikes, fogo, creep
   - i-frames e personagens especiais

## Rodar os testes do planner

Na raiz do projeto (PowerShell):

```
& "$env:LOCALAPPDATA\Programs\Lua\bin\lua.exe" tests/planner_test.lua
```

Todos devem sair `ok`.

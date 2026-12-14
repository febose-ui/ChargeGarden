# ChargeGarden Portuguese copy glossary

This glossary is the pt-PT terminology contract for the app and website. It favours Apple's own European Portuguese macOS terminology where Apple publishes one; product-specific ChargeGarden terms are chosen once and then reused. It is enforced by `NativeApp/ChecksSwarmL10n.swift`.

## Canonical terms

| English | European Portuguese | Notes |
|---|---|---|
| screen | ecrã | Never `tela`. A hardware display may be `monitor` when Apple's copy means the external hardware. |
| screen saver | proteção de ecrã | Apple pt-PT uses this as a noun. |
| user | utilizador | Never `usuário`. |
| settings | definições | Never `configurações` for preferences. `Setup` may be `configuração` when it means the guided setup flow. |
| file | ficheiro | Never `arquivo`. |
| backup / back up | cópia de segurança / criar uma cópia de segurança | Do not use the anglicism `backup` in user copy. |
| menu bar | barra de menus | Plural `menus`, matching Apple pt-PT. |
| sleep | modo de pausa / pausa | Apple pt-PT uses `modo de pausa`; never `suspensão` or `repouso` for the macOS state. |
| wake | reativar / reativação | Avoid the calque `acordar` in interface copy. |
| power adapter | adaptador de corrente | Apple pt-PT term. Do not mix in `adaptador de alimentação`. |
| plugged in | ligado à corrente | For unplugging use `desligar da corrente` or `desligar o cabo`; do not use bare `desligado` when power state is meant. |
| power source | fonte de alimentação | Matches Apple's battery copy; do not mix with `fonte/fontes de energia`. `On Battery` is `Com bateria`; `On Power Adapter` is `Com adaptador de corrente`. |
| charger | carregador | Acceptable in explanatory prose, but prefer `adaptador de corrente` when identifying the hardware or macOS setting. |
| battery health | saúde da bateria | Do not substitute `integridade`. |
| charge target | objetivo | Never `destino` or `alvo` for the charge target. |
| sensor data is reported | dados comunicados | Use `comunicar`; avoid the calques `reportar` and `informado` in this context. |
| live / real-time | em tempo real | Do not mix `ao vivo` and `em direto` for status/readings. |
| Power Flow | Fluxo de potência | Electrical power is measured in watts (`potência`); reserve `energia` for energy use/consumption. |
| Low Power Mode | modo de baixo consumo | Apple pt-PT term. The short badge `Low Power` is `Baixo consumo`. |
| High Power Mode | modo de alta potência | Apple pt-PT term. |
| Top Up (feature/state) | carga completa | Lower-case in running text. |
| Top Up (action) | carregar até 100% | Infinitive for buttons/actions. |
| Discharge (noun) | descarga | The verb is `descarregar`; avoid the noun-like calque `descarregamento` in UI copy. |
| Charge Control | Controlo de carga | Feature name; use `controlo`, not the verb form `controle`. |
| lid-closed operation | tampa fechada | Never leave `clamshell` untranslated. |
| press and hold | manter premido | Never `premir e segurar` or `pressionar e manter pressionado`. |
| helper | auxiliar / auxiliar de carregamento | Use the long form when first introduced, the short form afterwards. |
| link | ligação | `URL` remains an acronym; do not use `link` in prose. |
| dashboard | painel | Already established in the app. |
| onboarding | configuração inicial | Avoid the corporate calque `integração`; a setup survey is an `inquérito`, not a `pesquisa`. |
| popover | popover | Retained as a macOS UI term. |
| widget | widget | Retained as a macOS UI term. |

## Language and formatting rules

- Portuguese copy is European Portuguese, not Brazilian Portuguese: `ecrã`, `utilizador`, `definições`, `ficheiro`, `modo de pausa`, `ligado à corrente`.
- Buttons and menu items normally use the infinitive (`Adicionar`, `Aplicar`, `Remover`); instructional prose may use the imperative (`clique`, `ative`, `escolha`) consistently.
- Numbers use the pt-PT locale (`12,5`), percent uses Foundation's pt-PT percent format (`80%`), and units are separated from numbers by a non-breaking space (`12,5 W`, `29,7 °C`, `5 103 mAh` when grouping applies). Compact duration unit letters stay attached (`2h 05m`) while the component separator is non-breaking.
- Plurals are chosen by typed copy functions (`1 ciclo`, `2 ciclos`; `1 dia medido`, `2 dias medidos`), never by concatenating `s` in code.
- Dynamic values are inserted into complete translation templates after being formatted through `DisplayFormat`; copy must not concatenate raw numbers, percent signs or units in view/model code.

## Machine-enforced rules

The check reads the `forbidden` entries below literally. Keep them synchronized with the prose above when editing the glossary.

- forbidden: suspens | use `pausa`/`modo de pausa`
- forbidden: repouso | use `modo de pausa`
- forbidden: tela | use `ecrã`
- forbidden: usuário | use `utilizador`
- forbidden: configurações | use `definições` for settings
- forbidden: arquivo | use `ficheiro`
- forbidden: backup | use `cópia de segurança`
- forbidden: clamshell | use `tampa fechada`
- forbidden: conectad | use `ligado`
- forbidden: conectar | use `ligar`
- forbidden: desconect | use `desligar`
- forbidden: alto desempenho | use `alta potência`
- forbidden: reportar | use `comunicar`
- forbidden: reporta | use `comunica`
- forbidden: reportou | use `comunicou`
- forbidden: reportaram | use `comunicaram`
- forbidden: informad | use `comunicado/comunicada`
- forbidden: destino | use `objetivo` for a charge target
- forbidden: alvo | use `objetivo` for a charge target
- forbidden: segurando | use `a manter` or `manter` according to context
- forbidden: premir e segurar | use `manter premido`
- forbidden: pressione | use `prima` in instructional prose
- forbidden: mantenha pressionado | use `manter premido`
- forbidden: ao vivo | use `em tempo real` for live status/readings
- forbidden: em direto | use `em tempo real` for live status/readings
- forbidden: acordar | use `reativar`
- forbidden: acordado | use `ativo`
- forbidden: esperando | use `à espera`
- forbidden: barra de menu | use `barra de menus`
- forbidden: gama | use `intervalo`
- forbidden: trecho | use `intervalo` or `sequência`
- forbidden: adaptador de alimentação | use `adaptador de corrente`
- forbidden: fonte de energia | use `fonte de alimentação`
- forbidden: fontes de energia | use `fontes de alimentação`
- forbidden: integração | use `configuração inicial` for onboarding
- forbidden: pesquisa de configuração | use `inquérito` for a survey
- forbidden: fluxo de energia | use `fluxo de potência`
- forbidden: integridade | use `saúde` for battery health
- forbidden: mediaanálise | preserve the process name `mediaanalysisd`
- forbidden: slider | use `controlo deslizante`

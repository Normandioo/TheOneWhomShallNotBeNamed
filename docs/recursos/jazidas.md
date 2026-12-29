# Jazidas: as regras e de onde vêm

Código: `scripts/world/PlanetMinerals.cs` (tabela `DepositTypes`). Consulta em 28/12/2026, por resumos de busca; as páginas completas não
foram lidas. As **quantidades de jazidas, as chances de cada mineral e os limites em km são escolhas de projeto**, sem calibração.

## Ambientes (0 a 1, em grade de ~40 km)

- **Arco, choque, rifte e serra antiga:** os campos das placas que ergueram o relevo.
- **Cráton:** mais de ~150 km de cinturões, ~100 km de riftes e ~150 km do mar, crescendo para dentro. Substitui a idade da rocha,
  que o gerador não tem.
- **Bacia:** terra baixa e plana fora das serras, mais espessa no pé delas e nos riftes.

## O que tem fonte

| Tipo | O que a fonte diz |
|---|---|
| Pórfiro | [USGS](https://pubs.usgs.gov/sir/2010/5070/b): arcos de continente e de ilhas; cobre, molibdênio, ouro, prata |
| Epitermal | [USGS](https://pubs.usgs.gov/publication/sir20105070Q): vulcanismo em terra, em margens convergentes; às vezes mercúrio. [Tipo alcalino](https://pubs.usgs.gov/publication/sir20105070R): também rifte |
| Sulfeto vulcânico | [USGS](https://pubs.usgs.gov/sir/2010/5070/c): arcos, retroarcos e dorsais; cobre, zinco, chumbo, ouro, prata |
| Ouro de cordilheira | [USGS](https://www.usgs.gov/publications/orogenic-gold-and-geologic-time-a-global-synthesis): cinturões de choque e de acreção |
| Granito com estanho | [USGS](https://pubs.usgs.gov/bul/b1693/html/bull2i5q.htm): granitos tardios das cordilheiras |
| Pegmatito | [USGS](https://pubs.usgs.gov/of/2013/1008): interior dos cinturões de choque; lítio, tântalo, berilo |
| Rubi | [GIA](https://www.gia.edu/gems-gemology/winter-2019-geology-of-corundum-and-emerald-gem-deposits): mármores do choque do Himalaia; safira também em basalto |
| Ofiolito | [USGS](https://pubs.usgs.gov/bul/b1693/html/bull3lr9.htm): cromo em pedaços de crosta oceânica |
| Ferro em faixas | [Heimann](https://journals.ku.edu/treatiseonline/article/download/16273/14642/39125): plataformas estáveis; [Bekker et al. 2010](https://people.earth.yale.edu/sites/default/files/files/Planavsky/8_%20Bekker%20et%20al%20Econ%20Geo%202010.pdf): margens passivas, com auge entre 2,6 e 2,4 bilhões de anos; manganês associado no [Kalahari](https://webarchive.library.unt.edu/eot2008/20081105215000/http:/pubs.usgs.gov/of/1995/ofr-95-0831/CHAP32.pdf) |
| Intrusão em camadas | [USGS](https://pubs.usgs.gov/sir/2010/5070/e): crátons estáveis ou riftes; cromo e [platina, paládio](https://pubs.usgs.gov/of/2012/1010) |
| Kimberlito | [GIA](https://www.gia.edu/gems-gemology/WN13-advances-diamond-geology-shirey): diamante na parte mais antiga do cráton (regra de Clifford) |
| Alcalina | [USGS](https://pubs.usgs.gov/sir/2010/5070/j): terras raras, nióbio, fosfato, fluorita. O rifte não veio nos resumos |
| Derrame | [Paraná](https://link.springer.com/article/10.1007/s00126-024-01310-2): ametista em basalto |
| Chumbo e zinco | [USGS](https://pubs.usgs.gov/sir/2010/5070/a/): plataformas na frente das cordilheiras; fluorita e barita são acessórias |
| Cobre sedimentar | [Springer 2023](https://link.springer.com/content/pdf/10.1007/s00126-023-01227-2.pdf): segunda maior fonte de cobre e a maior de cobalto; bacias de rifte |
| Arenito | [USGS](https://pubs.usgs.gov/publication/70241083): urânio e vanádio em arenitos de rio, no continente |
| Laterita | [USGS](https://pubs.usgs.gov/sir/2010/5070/h/): níquel e cobalto até 26° do equador, sobre rocha ultramáfica. [Bauxita](https://en.wikipedia.org/wiki/Laterite): calor, chuva e terreno plano |
| Evaporito | [Salmouras, USGS](https://pubs.usgs.gov/of/2011/1283): bacias fechadas; potássio, lítio, boro, sal. [Boro](https://eprints.soton.ac.uk/443224/): perto de vulcões. [Nitrato](https://repository.lsu.edu/geo_pubs/198): só em deserto extremo |
| Praia | [USGS](https://pubs.usgs.gov/sir/2010/5070/l): titânio e zircônio em areias de costa |
| Fosforito | [USGS](https://pubs.usgs.gov/bul/b1693/html/bull74kl.htm): ressurgência, até ~40° de latitude, sobretudo em costas oeste |
| Carvão, petróleo e gás | [Bacias sedimentares](https://en.wikipedia.org/wiki/Sedimentary_basin) |

## Rochas com minério

Além das jazidas, há afloramentos pobres a cada ~400 km em toda a terra sem gelo (tabela `OreRocks`). Cada um é a rocha que o mapa
`Bedrock.png` tem ali e traz o que ela costuma conter: calcário, granito, basalto com ferro, peridotito com cromo e níquel. Em terra
quente, úmida e plana, metade vira **bauxita** (alumínio) ou **laterita** (ferro). As chances são conhecimento geral e escolha de
projeto, sem fonte conferida. Com elas e com as jazidas menos agrupadas, 95% da terra fica a até 300 km de algum mineral (antes, 64% na semente 4215).

**Tamanho das jazidas:** sorteio log-normal com desvio 2,28, para os 10% maiores guardarem 84% do metal, como no cobre da Terra
([Singer 1995](https://www.usgs.gov/publications/world-class-base-and-precious-metal-deposits-a-quantitative-analysis)).

## Áreas

Cada jazida ocupa uma área: a típica do tipo (tabela `Reasons`, em `PlanetMinerals.cs`) × porte (pequena 0,4; média 1; grande 2,5; gigante 6)
× uma variação do lugar; os afloramentos têm ~20.000 km². É a região mineral, não só a mina. Os valores são escolha de projeto, sem fonte
conferida. A área não é gravada (`DepositArea` a recalcula sempre igual) e serve à tabela, ao mapa e ao clique; o país e as cidades
continuam olhando o centro. O contorno (`Terrain.Outline`) para na margem, então perto da água o desenho é menor que o número.

## Quantidades

Cada jazida guarda `quantidade mediana do mineral × tamanho` (tabela `MineralAmounts`, em `RegistryMinerals.cs`), com dois algarismos. As
medianas foram escolhidas para a soma de um planeta ficar na ordem de grandeza das reservas da Terra; esses totais, os teores típicos e
quanto uma pessoa tira por mês são de conhecimento geral, sem fonte conferida. Preciosos e gemas em kg, o resto em toneladas.

**Sem fonte conferida (conhecimento geral):** lápis-lazúli, turquesa, jade, amianto, grafita, talco, mármore, ardósia, topázio, água-marinha,
esmeralda, enxofre, obsidiana, pedra-pomes, gipsita, bismuto, arsênio, antimônio no ouro de cordilheira,
turmalina, granada, feldspato, mica, quartzo, caulim, tungstênio, opala e as pedreiras. O aluvião segue a descida real do terreno a partir da jazida.

## Limites

- O carvão depende do clima antigo, que o gerador não simula: aparece em qualquer bacia.
- Fora dos desertos de hoje o sal é raro, no lugar de mares que secaram.
- Um planeta sem choque de continentes quase não tem rubi, mármore ou lápis-lazúli, e pode não ter nenhum.
- A rocha do mapa é sorteada dentro de cada ambiente; o afloramento herda esse sorteio.
- Os minerais são calculados sobre o relevo original; o botão só deixa de fora os lugares que o autor afundou no mar.

## Conferir

`godot --headless --path . -s tools/gerar_jazidas.gd -- <pasta do mundo> <arquivo.json>` gera duas vezes, compara e grava o arquivo, sem mexer no mundo.

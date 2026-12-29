# Plano: minerais no gerador de planetas

Proposta de 28/12/2026, fases 1 a 4 feitas (regras em `jazidas.md`, código em `PlanetMinerals.cs` e `RegistryMinerals.cs`); falta a 5. Troca o jeito de gerar minerais e a tela de Recursos.

## Por que refazer

- A versão atual cresce manchas de até ~300 km em volta de centros sorteados: parecem bolas, não jazidas.
- Ela decide pela cor de `Bedrock.png`. Nos planetas gerados, a rocha é sorteada dentro de cada ambiente (`Pick`), então a regra
  segue em boa parte o sorteio. O sinal de verdade está nas placas: arco, colisão, rifte, serras antigas.
- Cada mineral é gerado sozinho. Na natureza eles vêm juntos (cobre, molibdênio e ouro na mesma jazida).
- Cada recurso em área usa uma camada de ~16 MB que fica na memória: inviável com dezenas de minerais.

## A ideia nova: gerar jazidas

O gerador cria **jazidas**. Cada uma tem um tipo, um lugar, um tamanho e os minerais que aquele tipo dá na Terra.
As jazidas são pontos, agrupados em cinturões: poucas gigantes, muitas pequenas. Cada mineral ganha quantidade e teor.

| Tipo de jazida | Onde aparece | Minerais |
|---|---|---|
| Pórfiro | Serras de arco (oceano sob continente) | cobre, molibdênio, ouro, prata; turquesa se o clima for árido |
| Epitermal | Perto de vulcões de arco e rifte | ouro, prata, mercúrio, antimônio, opala |
| Granito, greisen e skarn | Colisão de continentes e raiz dos arcos | estanho, tungstênio, bismuto, ferro, granito |
| Sulfeto vulcânico | Arcos e serras antigas | cobre, zinco, chumbo, prata |
| Ouro de cordilheira | Colisão e serras antigas | ouro, arsênio, antimônio |
| Pegmatito | Colisão e serras antigas | lítio, berílio, tântalo, feldspato, mica, quartzo, esmeralda, água-marinha, topázio, turmalina |
| Metamórfico | Colisão, serras altas | rubi, safira, granada, lápis-lazúli, grafita, talco, mármore, ardósia |
| Fundo oceânico erguido (ofiolito) | Faixa dos arcos e da colisão | cromo, amianto, jade |
| Ferro em faixas | Cráton | ferro, manganês |
| Intrusão em camadas | Cráton e grandes derrames | platina, paládio, cromo, níquel, cobalto, vanádio, titânio |
| Kimberlito | Centro do cráton | diamante |
| Alcalina e carbonatito | Rifte continental | terras raras, nióbio, fosfato |
| Derrame de basalto | Províncias de derrames | ametista |
| Bacia com chumbo e zinco | Bacia sedimentar, borda de serra | chumbo, zinco, prata, fluorita, barita |
| Cobre sedimentar | Bacia de rifte | cobre, cobalto |
| Urânio em arenito | Bacia continental | urânio, vanádio |
| Laterita | Clima quente e úmido, terreno plano | alumínio (bauxita), níquel, cobalto, caulim |
| Evaporito | Lago e bacia de clima árido | sal, gipsita, potássio, boro, nitrato, lítio |
| Aluvião e praia | Rio abaixo de uma jazida, ou na costa | ouro, estanho, diamante (conforme a origem), titânio, zircônio |
| Fosforito | Plataforma e bacia de costa | fosfato |
| Bacia orgânica | Bacia sedimentar espessa | carvão, petróleo, gás natural |
| Vulcânico recente | Vulcões, inclusive pontos quentes | enxofre, obsidiana, pedra-pomes |
| Pedreira | Planície, bacia, vale de rio | calcário, argila, areia |

## Catálogo (69)

A Terra tem milhares de espécies minerais; "todos" aqui são os que têm uso.

- **Metais do ferro e ligas (10):** ferro, manganês, cromo, níquel, cobalto, molibdênio, vanádio, tungstênio, titânio, nióbio
- **Metais comuns (9):** cobre, chumbo, zinco, estanho, alumínio, mercúrio, antimônio, arsênio, bismuto
- **Preciosos (4):** ouro, prata, platina, paládio
- **Raros e estratégicos (6):** lítio, berílio, tântalo, terras raras, urânio, zircônio
- **Gemas (13):** diamante, rubi, safira, esmeralda, topázio, turmalina, água-marinha, granada, jade, opala, ametista, lápis-lazúli, turquesa
- **Industriais (17):** sal, gipsita, potássio, boro, nitrato, fosfato, enxofre, fluorita, barita, grafita, talco, mica, feldspato, quartzo, amianto, obsidiana, pedra-pomes
- **Construção (7):** calcário, mármore, granito, ardósia, argila, caulim, areia
- **Energia (3):** carvão, petróleo, gás natural (não são minerais no sentido estrito)

## Tela Recursos

- Tabela no padrão de Cidades (`DataTable`): **Recurso, Categoria, Locais, Quantidade**; busca, filtro por categoria e totais.
- Escolher um recurso abre a tabela dos locais: **Local, Tipo de jazida, País, Tamanho**, com "Ver no mapa" e "Por que aqui?".
- O mapa mostra só as jazidas do recurso escolhido. No modo com todos, cada jazida aparece uma vez.
- Criar, pintar e editar à mão continuam.

## Escopo

- Vale para planetas gerados. O Evron importado não tem semente nem placas: continua com o gerador antigo, assim como
  vegetação e animais.
- Planeta novo já nasce com minerais. Os que já existem só os ganham por um botão; nada é sobrescrito.
- O relevo, o clima e as rochas não mudam.

## Cuidados técnicos

- `Crust` e `Rifting` são descartados do cache de placas (`PlanetGenerator.cs`, fim do `Generate`) e `Geology` limpa o cache: guardar
  antes o que as jazidas usam. Testar tanto na criação quanto num mundo já gravado.
- Cráton e bacia sedimentar são campos novos (longe das bordas, crosta espessa, pouco soerguimento; e o oposto, baixo e com sedimento).
- Sorteio com um `Stream` próprio, ainda não usado.
- `_geology` grava como imagem tudo o que recebe: a lista de jazidas vai para um arquivo próprio na pasta do mundo.
- O banco importa a lista uma única vez. Jazida apagada pelo autor não volta; manual e fixada não mudam.
- Os ids das ocorrências são compartilhados com as áreas, que param em 60.000: cerca de 4.500 ocorrências por planeta, e a gravação recusa se sobrarem menos de 10.000 ids.
- `category` continua `mineral` (a renovação e a cobertura leem esse valor); o grupo (metal, gema...) é um campo à parte.
- Os tutoriais e as suítes de recursos e HUD usam o painel atual e precisam acompanhar.
- Uma cidade perto de uma jazida com quantidade passa a poder produzir o mineral: conferir o efeito na economia.

## Fases (cada uma termina com captura para aprovação)

1. **Regras:** conferir cada tipo de jazida numa fonte e registrar em `perfis.md`. A tabela acima é conhecimento geral, ainda sem fonte.
2. **Jazidas num mapa:** gerar numa semente e exportar imagens e contagens, sem banco e sem tela. É aqui que se julga o resultado.
3. **Gravar no mundo:** na criação do planeta e pelo botão.
4. **Tela:** tabela, locais e mapa.
5. **Fechamento:** suítes completas, só com o ok do usuário.

# Recursos: contratos (etapa 0)

Base: `Plano_Recursos_Populacao_Economia_Evron_v1.pdf` (25/11/2026). Este documento fixa o que as etapas seguintes não podem
quebrar. "Vale agora" = implementado na etapa 1. "Reservado" = decidido, ainda sem tabela nem código.

## Identidade e mundo (vale agora)

- Tipo de recurso e ocorrência têm ID inteiro próprio, `autoincrement`: um ID excluído nunca é reusado por outro registro.
  Desfazer uma exclusão devolve o mesmo ID.
- Os dois apontam para `world(id)`.
- Só o nome é obrigatório no tipo. Na ocorrência, só o tipo e a geometria.

## Geometria (vale agora)

- Ocorrência é **ponto** (um local pequeno) ou **área pintada**. Não há contorno desenhado ponto a ponto nem disco.
- A área é pintada como os países: pincel, balde, borracha, conta-gotas e fronteira, na mesma grade (~9,8 km por pixel).
- Uma camada por recurso (`recurso:<id do tipo>`); o dono de cada pixel é o ID da ocorrência. Recursos diferentes se sobrepõem;
  duas ocorrências do mesmo recurso, não. O ID de uma área vai até 65.534.
- Ocorrência não é `place`: jazidas não entram nos menus de lugares.
- Uma ocorrência sobre várias regiões ou países é uma só. Dividir por país será participação espacial, nunca cópia.
- Percurso (linha) e "referência a uma região" ainda não existem.

## Catálogo, unidades e ocorrências (vale agora; migração 21)

- Categorias: Minerais, Vegetação, Animal, Manufatura (ou nenhuma). Manufatura são os produtos fabricados; as outras, recursos naturais.
- Cada bem tem uma unidade, de uma lista com dimensão (massa: kg, t; volume: m³, L; área: ha, km²; contagem: unidade, cabeça;
  energia: kcal) ou "outra" (texto). Não há conversão: produção, estoques e reservas usam só a unidade do próprio bem.
- Cada bem diz quanto uma pessoa produz por mês (padrão 1) e se é renovável (sem escolha do autor: vegetação e animal sim; mineral e sem
  categoria não). Não há receitas, insumos, instalações nem capacidades.
- Ocorrência: teor (%), profundidade (m), acesso, renovação por ano, política da reserva (normal, reposta pelo autor, bloqueada) e
  validade no tempo (existe de/até). Mudar a validade é uma mudança no mundo com data; mover no mapa é correção editorial.
- Quem conhece (cadastro, período, estimativa própria) e direitos (controle, acesso, exploração, com período) são registros à parte,
  sem desfazer, sem efeito automático na produção.
- A divisão de uma área entre países é uma consulta pelo território pintado: a ocorrência e o tamanho dela continuam um só.
- Não preenchido, desconhecido e zero são estados diferentes. Um lugar sem tamanho não produz.

## Tempo e produção (vale agora; motor `producao-4`)

- Instantes = `int64` de segundos universais. A produção é um módulo do relógio: na meia-noite do dia 1 de cada mês, processa o
  mês que terminou. Consultar o passado não processa nada.
- O mês processado fica em `production_run`, na mesma transação dos estoques. O relógio é salvo em outro arquivo: se ele voltar a
  um mês já feito, o mês não se repete (o banco pode ficar à frente do relógio, nunca atrás).
- Estoque = soma de `stock_movement` (produção, consumo, intervenção), nunca negativo. O que já saiu de uma jazida = a soma
  das movimentações com `occurrence_id`, menos a renovação; nada mais é gravado, então refazer o passado devolve o rendimento.
- Produção do mês = pessoas no bem × o que cada uma produz (não depende de quantos dias o mês tem). Fabricado sai em qualquer cidade;
  bem da natureza precisa de uma ocorrência dele ao alcance. Renovável não se gasta.
- O que não se renova trabalha por rendimento, não por estoque (`Vein`, em `RegistryProduction.cs`). `reserve` é o tamanho R; a gente que cabe
  é K = √(1000 × R ÷ (por pessoa × 1.200)). N pessoas tiram por mês q × por pessoa × K × (1 − e^(−N÷K)), vezes a queda 1 ÷ (1 + 3 × extraído ÷
  (K × por pessoa × 1.200)), que nunca chega a zero: uma jazida cheia rende metade em uns 80 anos. q é o teor diante do típico do mineral e,
  nas do gerador, uma variação própria do lugar (0,7 a 1,3). São escolhas de projeto, sem calibração.
- A gente de uma cidade se divide entre as jazidas ao alcance, mais onde cabe e rende mais; a de todas as cidades conta junta, e cada uma leva
  pela gente que pôs.
- Exceção: os cristais azuis do meteoro têm quantidade contada e acabam.
- Não há desfazer na configuração da produção nem nas intervenções: elas são histórico. Corrige-se com outra intervenção.
- Quem produz o quê: um perfil é uma lista de bens com peso; a cidade recebe vários, cada um com um peso. A gente que sobra das
  atividades à mão (a exceção) vai para os perfis com algum bem possível ali, pelo peso deles, e dentro de cada um pelo peso dos bens.
  Numa cidade com população, a comida vem antes dos perfis: ela planta sozinha o que precisa (`docs/arquitetura.md`, O mês do mundo).
  Isso é refeito no começo de cada mês e a cada mudança.
- Toda cidade tem economia. Os trabalhadores são a % padrão do mundo sobre a população, a % própria da cidade ou um número digitado;
  são refeitos no começo de cada mês. Sem população, só o número digitado.
- Renovação: o que saiu volta (por ano × dias ÷ 365), e o rendimento com ele; fica em `occurrence_state`, fora do desfazer.
- Estoque numa data = a soma das movimentações até ela. Totais por país = soma das cidades no território (consulta).
- Ainda não existe: cultivo sazonal (etapa 6), transporte, consumo de outros bens além da comida, perdas no armazenamento, insumos e cadeias de produção.

## Proteções e geração (valem agora, etapa 2)

- A geração só substitui ocorrências **geradas e não fixadas**. Manuais e fixadas nunca são alteradas nem apagadas.
- Editar uma gerada (pintar, mover, renomear, anotar, pegar com o conta-gotas) a **fixa**. "Fixada" pode ser ligada e desligada.
- Excluir uma gerada, ou tirá-la na prévia, grava uma **supressão**: sugestões com centro a até o raio dela (no máximo 200 km) ficam
  de fora. "Liberar sugestões removidas" apaga as supressões do recurso.
- Fixar e suprimir não mudam as outras sugestões: os centros são escolhidos antes de aplicar as proteções. A área do autor, porém,
  recorta as manchas vizinhas.
- Mesma regra, semente, mapas e relevo dão o mesmo resultado. Cada geração grava versão do algoritmo, regra, camadas e data.
- Prévia antes; aplicar é um comando só, com desfazer. Se o mundo mudou desde a prévia, aplicar é recusado.
- Limite: proteção é da ocorrência inteira; fixar um campo só não existe.
- Reservado (etapa 3): comportamento na simulação (suspender consumo, só apresentação ou reposição autoral), separado da proteção
  contra geração.

## Desfazer (vale agora)

- Cada operação do catálogo ou de ocorrência é um comando na pilha comum (`command_stack.gd`), junto com terreno e território.
- O comando (`ResourceEdit.cs`) guarda a linha inteira antes e depois. A pintura é um `TerritoryEdit`. Excluir uma área junta os
  dois num comando só. Desfazer restaura a operação completa.
- O catálogo é gravado na hora; a pintura, ~1,5 s depois, como a dos países. Desfazer também grava. A pilha não sobrevive a fechar o programa.
- Um tipo com ocorrências não pode ser excluído (exclua ou mude as ocorrências antes): nada some em cascata.
- Editar campos de domínio (países, culturas...) continua sem desfazer.

## Integração com o banco (conferida na etapa 1)

- Migração nova no fim de `Registry.Migrations`; nenhuma antiga muda. Banco de versão maior é recusado.
- Exportar e importar `.world` copiam o banco inteiro (`VACUUM INTO`), então as tabelas novas vão junto.

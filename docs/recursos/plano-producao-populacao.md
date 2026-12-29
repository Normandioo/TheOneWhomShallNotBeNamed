# Plano: produção e população como um sistema só

Escrito em 29/12/2026. Etapas 1 e 3 calculadas; a etapa 2 ficou para depois. Os números marcados com (a calibrar) são pontos de partida, não medidas.

## O que foi decidido com o autor

| Pergunta | Escolha |
|---|---|
| O que incomoda hoje | um não afeta o outro, dá trabalho, é simples demais, é difícil de entender |
| Quem decide a produção | a cidade se organiza sozinha; o autor trava ou muda o que quiser |
| Como é a população | por ocupação, com cultura e religião |
| Fabricados gastam produtos? | sim, bem simples; com espaço para receitas detalhadas no futuro |

## O que existe hoje

- Produção = pessoas × quantidade fixa. Nada acontece sem atividade econômica criada e aplicada pelo autor.
- População = um número por cidade. Só a comida liga os dois lados, e ela vem desligada (`comida_bem` = 0).
- A produção roda antes da demografia, em módulos separados. Recalcular refaz a população, mas não a produção.
- A cidade tem dois alcances: 50 km para extrair e 30 km para se alimentar.
- Planeta novo só tem minerais: uma cidade automática não acharia comida.
- Dados a preservar no mundo principal (contado numa cópia, v32): 6 cidades, **nenhuma com população em número**, 2 atividades
  econômicas, 3 produções à mão, 46 movimentações, 58 meses de produção. Nenhuma composição de cultura ou religião.
- O PDF que originou o sistema (`Plano_Recursos_Populacao_Economia_Evron_v1.pdf`) não está no projeto; este plano não o consultou.

## Como vai funcionar

### O mês, numa ordem só

1. **Trabalho:** a cidade reparte as pessoas entre as ocupações.
2. **Produção:** comida, extração e, depois, fabricação.
3. **Comércio** (etapa 3): sobras vão para quem precisa.
4. **Consumo:** as pessoas comem e usam produtos.
5. **População:** nascimentos, mortes, fome e, na etapa 4, mudança de cidade.

Tudo numa transação só. O mesmo mês nunca roda duas vezes, como hoje.

### Comida sai da terra

- A terra em volta da cidade produz comida conforme o bioma, sem o autor configurar nada. Reaproveita os fatores por bioma da demografia.
- Um alcance só por cidade. Entre cidades próximas, cada pedaço de terra é da mais perto, para não alimentar duas.
- Cada camponês alimenta cerca de 4 pessoas em terra boa (calibrado na etapa 1). Muita gente na mesma terra rende menos por pessoa.
- A população da cidade inclui o campo em volta dela.
- O teto fixo de população sai: quem limita a cidade passa a ser a comida.

### A cidade decide, o autor trava

Prioridade: comida; depois o que falta para fabricar o que ela usa; depois minérios e produtos para troca.

- O autor pode travar uma ocupação ou produto ("300 pessoas no cobre"). A cidade organiza o resto.
- As produções à mão de hoje viram travas. As atividades econômicas aplicadas viram preferência: a cidade puxa para aqueles produtos
  depois de garantir a comida.
- "% que trabalha" continua, com padrão de 50% (a calibrar) onde nada foi definido.
- Cidade sem população em número não entra na conta: a tela pede o número e sugere um, pela terra em volta.
- Minério que ninguém usa não é extraído sozinho. O autor pode desligar um produto no mundo todo (urânio num mundo medieval).

### População em grupos

- Um grupo = cidade + ocupação + cultura + religião + pessoas. A soma dos grupos é a população da cidade.
- Ocupações: camponeses, mineiros, artesãos, comerciantes, elite e sem trabalho.
- Cultura e religião não informadas ficam "desconhecida", nunca inventadas.
- Com percentuais separados de cultura e religião, o cruzamento é estimado por proporção e aparece como estimativa.
- Número fixado pelo autor prevalece: os grupos são ajustados para somar aquele total.
- Grupos muito pequenos se juntam ao maior parecido da mesma cidade, para o banco não crescer sem limite.
- Cultura e religião primeiro só acompanham as pessoas. **Não mudam a economia** neste plano.

### Fabricação simples

- O produto diz do que é feito: "1 ferramenta gasta 2 de ferro e 1 de madeira". Faltou um, produz só o que der.
- Uma tabela à parte guarda produto → ingrediente → quantidade.
- **Espaço para receitas detalhadas:** no futuro, um produto passa a ter vários "modos de fazer" (com instalação e técnica), e os
  ingredientes de hoje viram o primeiro modo. Não se cria nada disso agora.

### Entender o que acontece

Cada cidade abre com uma frase, por exemplo: "Cresceu 52 pessoas. Sobra comida para 3 meses. Falta madeira para fazer ferramentas."
Abaixo dela: ocupações em barras, comida, produtos e o porquê de cada número. As configurações ficam recolhidas.

### Corrigir o passado

- Recalcular refaz produção e população juntas, do mês escolhido em diante.
- Intervenções do autor no estoque e números fixados ficam. Reserva gasta nos meses refeitos volta antes do recálculo; por isso a
  renovação das jazidas passa a ser guardada por mês.
- Se uma retirada antiga do autor não couber no estoque novo, tira só o que houver e avisa.
- Os meses calculados pelo sistema antigo ficam como histórico. O recálculo só alcança meses do sistema novo.

## Etapas

Cada etapa é utilizável sozinha e só segue com o ok do autor, depois de ver capturas.

| Etapa | O que o autor vê | Como se confere |
|---|---|---|
| **1. A cidade vive sozinha** | Digita só a população; a cidade planta, come, extrai, cresce ou passa fome, e explica. Ocupações na tela. | Cidade em terra boa cresce e em deserto encolhe; comida que entra − comida que sai = estoque; travas respeitadas; recalcular dá o mesmo resultado |
| **2. Produtos com ingredientes** | Madeira, tecido, ferramentas e outros já prontos; o que a cidade usa e o que falta | Nada é fabricado sem ingrediente; o gasto bate com a produção |
| **3. Comércio** | Linhas no mapa entre cidades que trocam; mina em deserto vive de comida comprada | O que sai de uma cidade é o que chega na outra; distância pesa. Sem moeda nem preço: troca por sobra e falta |
| **4. Cultura, religião e migração** | Composição por grupo; gente sai de onde falta comida ou trabalho e leva a cultura junto | Ninguém some nem aparece na mudança; os grupos somam o total |

Cultura e religião ficam para a etapa 4 porque só fazem diferença quando as pessoas se mudam. As colunas já nascem na etapa 1, para não
refazer o banco.

## Regras do mundo (decidido em 29/12/2026, ainda não feito)

Cada jogador escolhe ao criar o planeta; quem não mexe fica com o padrão.

| Regra | Opções | Padrão |
|---|---|---|
| Fome | suave, normal, dura | suave |
| Jazidas | cansam devagar, normal, rápido, nunca | normal |
| Cristais azuis | acabam ou cansam como as outras | acabam |

- Mudar no meio vale dali para a frente.
- **A moeda não entra aqui: cada país define a sua** (decisão do autor). O mundo só dá o padrão de quem não escolheu.
- Ordem: acelerar o cálculo, comércio e moeda (feitos); depois, os cofres gastarem.

## Moeda e impostos (feito em 29/12/2026)

- Vender comida gera moeda, na moeda do país de quem vende. O que foi pago em minério não gera.
- A elite recolhe o imposto sobre a venda, dividido entre o cofre da cidade e o do país. O resto fica com os comerciantes.
- Cada país escolhe na ficha (janela Relações): a moeda (várias podem existir, e países podem dividir uma) ou nenhuma, o imposto e a parte do país.
  A escolha tem data: refazer o passado usa a de cada época. O autor põe e tira dinheiro do cofre do país.
- Padrão do mundo: "Moeda", imposto de 10%, metade para o país. A comida de uma pessoa por um mês custa 1. São escolhas de projeto.
- **O dinheiro só acumula.** Ninguém deixa de comprar por falta dele: quem mais compra comida quase nunca vende, e a fome voltaria.
- Falta: os cofres gastarem, câmbio, política monetária, ouro e prata, impostos fixos ou por habitante.

## Comércio (feito em 29/12/2026)

- Só a comida é procurada. A cidade que não dá conta de se alimentar compra das que têm terra e gente livres; elas plantam a mais no mesmo
  mês para vender, e nunca passam fome por isso.
- Alcance de 1.500 km em linha reta e 100 rações por comerciante por mês, menos quanto mais longe. Os dois se mudam em Crescimento da
  população; alcance 0 desliga o comércio.
- Paga com parte do minério tirado no mês, trabalho por trabalho. Quem não tira minério recebe a comida e não entrega nada em troca (hoje, quase todas); a venda vira moeda de quem vendeu.
- Quem recebe minério só guarda: nada gasta minério enquanto não houver a etapa 2.
- A rota ignora mar, montanha e fronteira.
- Efeito: cidades passando fome caem de 9 para 3 no planeta de 129 cidades (2 anos) e de 43 para 17 no de 1.129 (6 meses). Em 10 anos, no de 129, ninguém
  mais passa fome.
- Cidade com atividade econômica aplicada pelo autor quase não vende comida: a gente livre dela vai toda para a atividade.

## Desempenho

- **Medido em 29/12/2026**, um mês sem a tela: 1.000 cidades em 0,4 s (era 1,7 s); 3.000 em 1 s (era 4,7 s). O catálogo, as ocorrências e as
  atividades são lidos uma vez por mês, e o `WorldDb` reaproveita as consultas já preparadas. Com o comércio, 3.000 cidades seguem em cerca de 1 s.
- Medida atual: avançar 1 ano leva cerca de 4 s num planeta com 129 cidades, uma delas produzindo.
- Meta: no máximo 5 s por ano com 130 cidades, todas ativas. Medir já no começo da etapa 1, antes da tela.
- Para isso, o saldo do estoque passa a ser guardado por mês, em vez de somar o histórico inteiro, e a terra e as jazidas ao alcance são
  calculadas uma vez por cidade e refeitas só quando o mapa muda.
- Os grupos ficam guardados em detalhe nos últimos 24 meses e, antes disso, uma vez por ano.

## Cuidados

- **Playtest em andamento:** trabalhar num ramo novo a partir da `main` do GitHub e não juntar nela até o fim do teste, porque tudo que
  entra na `main` vira versão para os testers.
- As missões "Achar minérios" e "Abrir uma mina" testam justamente esta tela. O cálculo da etapa 1 pode começar já; **a tela só é
  fechada depois de ler as respostas.**
- Migração nova no fim da lista, com a cópia automática de sempre, testada só em cópias do mundo.
- Nada de dado antigo é apagado: atividades econômicas, produções à mão, estoques e histórico são convertidos ou mantidos.

## Fica de fora

Estações do ano, instalações e técnicas, revoltas, efeitos de cultura e religião na economia, faixas de idade e a
criação automática de cidades em planetas novos.

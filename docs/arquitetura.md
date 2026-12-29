# Arquitetura do projeto

Gerenciador do mundo de Evron (proposta: `docs/Proposta_Projeto_Evron_RPG.pdf`, se presente). Godot 4.7 **.NET**: GDScript em quase tudo e C# no
núcleo de edição do terreno (os laços pixel a pixel), onde o GDScript era 10 a 17× mais lento.
Base copiada do Projeto Marte: a arquitetura, a câmera, o globo e os testes; o que era de Marte e do sistema solar saiu.

A regra que separa as camadas: **o mundo não conhece a tela**. Ele avisa por sinais, e quem mostra (vista e
interface) escuta. Assim dá para testar o mundo sem nenhum nó, e trocar a interface sem mexer nas regras.

```
scripts/
  main.gd          raiz de composição: cria os módulos, liga os sinais, roda o quadro. Sem regra do mundo.
  data/            o planeta e os mapas. Só funções estáticas.
    evron_geo.gd     raio (6.371 km, a Terra), lat/lon <-> direção <-> pixel, distância pela superfície
    EvronGeo.cs      a mesma convenção para o núcleo em C#
    evron_maps.gd    lê data/evron/: a altitude calibrada (float32) e as camadas PNG
    WorldDb.cs       (C#) SQLite do mundo: abrir, migrar por `user_version`, consultas com parâmetros, transação
  world/           o estado do mundo, sem tela.
    Terrain.cs       a altitude em memória (float[]) e os rios (byte[]); disco do pincel na esfera; vizinhos D8;
                     entrega as imagens para a GPU copiando só as linhas mexidas
    Registry.cs      (C#) os seis cadastros de domínio: entidades, nomes com papel e validade, vínculos tipados e datados
    RegistrySheet.cs (C#, parte do Registry) a ficha: campos como dados, valores, etiquetas, busca, duplicar, excluir, sociedade
    RegistryCalendar.cs (C#, parte do Registry) calendários locais, eras e o uso por entidade, com validade
    local_calendar.gd conversão universal <-> calendário local (funções sobre uma definição; usa o calendar.gd)
    RegistryPlaces.cs (C#, parte do Registry) lugares (ponto ou disco), presenças no mapa, estimativas e distribuições demográficas
    Territory.cs     (C#) a camada política: o dono de cada pixel (ushort, grade da altitude), pincel, balde, borracha, área em km²
    TerritoryNatural.cs (C#, parte do Territory) fronteiras naturais: crescer pela terra sem dono por custo (serra, rio, mar) e assentar no relevo
                     (Terrain.cs também dá os lagos do Gleba e a costa do mapa político: CoastImage, distância em km)
    RegistryTerritory.cs (C#, parte do Registry) as camadas pintáveis por nível (país, província, município, religião, cultura,
                     etnia, raça, idioma), a cor de cada cadastro e os avisos entre níveis
    TerritoryTiles.cs / TerritoryLayers.cs / TerritoryImport.cs / TerritoryBoundaries.cs (C#, partes do Territory) gravação em
                     tiles de 512 px, composição das camadas para a tela e máscara, importação de PNG, fronteiras vetoriais e contornos
    RegistryTypes.cs / RegistryRules.cs / RegistryWorldFile.cs (C#, partes do Registry) tipos, campos e camadas como dados;
                     regras declarativas e fixações; o mundo como pasta .world
    RegistryTerrain.cs (C#, parte do Registry) o relevo editado no banco, em blocos de 64 px com uma versão por data (`terrain_version`)
    RegistryChronicle.cs (C#, parte do Registry) diplomacia (situações entre países, com data) e crônica (o que aconteceu)
    RegistryUndo.cs  (C#, parte do Registry) o desfazer dos cadastros: gatilhos temporários que anotam o que muda entre BeginRecord e EndRecord
    RegistryResources.cs (C#, parte do Registry) catálogo de recursos e ocorrências; cada gravação devolve um ResourceEdit
    Vec.cs           (C#) vetor em double na esfera (distâncias)
    RegistryGeneration.cs / ResourceGenerator.cs / ResourcePlan.cs (C#) geração de sugestões: regra, candidatos, prévia e aplicar
    calendar.gd      o calendário universal: só conversões (365 dias, sem bissextos); tempo = segundos int64 desde a época
    world_clock.gd   o relógio oficial: presente, consulta, pausa, velocidade, eventos e o contrato dos módulos
    world_store.gd   salva e lê o relógio em JSON (user://evron_world.json), com .bak e troca atômica
    demo_module.gd   DEMONSTRATIVO: um evento e uma camada de teste que exercitam o contrato (sai com o 1º módulo real)
  app/             os controladores: ligam os painéis ao núcleo, um por assunto, e conversam por sinais (Main é quem liga).
    domain_hub.gd    as fichas: busca, ficha, vínculos, campos, lugares, calendários; segue o relógio (set_time/tick). É também o
                     contexto dos outros: o banco, a ficha aberta (current, open, reload, refresh_sheet) e o mapa de presenças
    territory_editor.gd o editor territorial (TerritoryEditor da especificação 17.5): modo pintar e suas ferramentas, camadas
                     sob demanda, imagem composta do globo, paleta e destaque do selecionado, máscara, avisos, importar PNG, gravação
    perf_monitor.gd  o monitor de desempenho (F3, arrastável): quadros, RAM, GPU, tempo das operações (PerfMonitor.start/stop) e perf.csv
    rules_controller.gd a janela de regras: montar, executar na data mostrada e fixar valores
    types_controller.gd o designer de tipos, campos, camadas do mapa, vínculos e relações entre países
    diplomacy_controller.gd o mapa por relação: a cor de cada país pela situação com o escolhido, a legenda e as mudanças feitas na ficha
    chronicle_controller.gd a janela da crônica: lista, filtros, gravar, apagar, ir à data e ao lugar, clique que escolhe o lugar
    cities_controller.gd a janela Cidades: a linha de cada cidade, abrir filtrada pela ficha de um país, excluir
    countries_controller.gd a janela Países: a linha de cada país (área, população, divisões), abrir a ficha e ver no mapa
    resource_controller.gd painel de recursos, camada das ocorrências e o clique no globo (colocar, mover, escolher)
    generator_controller.gd prévia, tirar sugestão pelo clique, aplicar e descartar
    world_files.gd   exportar e importar o mundo como pasta .world
    ruler.gd         a régua (botão Medir): pontos clicados e a soma dos trechos pela esfera
    demography_controller.gd o mês do mundo (produção e população juntas) e recalcular
  edit/            comandos de edição: toda mudança é um comando com desfazer e refazer.
    command_stack.gd pilha de desfazer/refazer, limitada a 4% da RAM (48 a 256 MiB); cada comando = nome + objeto com Undo/Redo/Bytes;
                     Batch junta vários num desfazer só; o sinal applied(cmd) avisa quem precisa reler depois de desfazer ou refazer
    RecordEdit.cs    uma operação nos cadastros como DADO: as linhas mexidas, com os valores de antes (Registry.BeginRecord/EndRecord)
    terrain_brush.gd pincel de terreno: modos, nomes, parâmetros e quando marcar (o que o GDScript usa)
    BrushKernel.cs   o trabalho pixel a pixel do pincel (todos os modos, erosão e rios)
    TerrainEdit.cs   uma pincelada como DADO: pixels mexidos, altura antes e depois (arrays; gravável no banco)
    TerrainNoise.cs  ruídos dos pincéis (fbm e cristas) na posição 3D da esfera
    TerritoryEdit.cs uma pincelada de território como DADO: pixels mexidos, dono antes e depois (8 bytes por pixel); vai na mesma pilha de desfazer
  view/            o globo na tela.
    globe_material.gd  o material (globe.gdshader); único lugar que escreve nos uniforms; guarda só a camada da tela
    globe_camera.gd    gira em volta do globo e dá zoom logarítmico, da órbita a ~17 km do chão; a luz vai junto; o botão direito gira a vista em volta do ponto no centro da tela, como no KSP
    globe_view.gd      SubViewport com a esfera e a câmera; converte a tela em ponto da superfície (hover e clique)
    tile_layer.gd      camada em blocos: escolhe os blocos da pirâmide pelo zoom, carrega em threads, cache limitado
    place_layer.gd     as presenças dos cadastros sobre o globo: discos translúcidos com aro, rótulos de tamanho fixo, uma cor por camada
  ui/              painéis: mostram valores e avisam por sinais.
    map_layers.gd    o catálogo das camadas: arquivo, grupo, legenda e o texto com a confiança da calibração
    layer_panel.gd   escolha da camada e leitura do cursor (lat/lon, altitude, terra/mar)
    top_hud.gd       o alto à esquerda: o botão Menu, que abre e fecha a fileira com um botão por janela
    tool_panel.gd    barra de baixo: modo (Navegar, Território, Relevo), desfazer e refazer; monta também a barra do relevo (edit_bar), o bloco do tempo e o fim do menu do alto
    mode_rail.gd     os modos de mapa, com o nome por extenso (um botão por grupo de camadas, com as variantes); em sincronia com o menu do layer_panel
    sun_crest.gd     o brasão (sol de raios ondulados com o escudo na cor do cadastro): logo da barra e cabeçalho da ficha
    search_panel.gd  busca nos cadastros (nome, filtro de tipo) e o menu "Novo" (seis tipos e a sociedade)
    sheet_panel.gd   a ficha: cabeçalho, resumo e rodapé de ações; cada página (Dados, Relações, Culturas…) é uma janela à parte
    sheet_overview.gd o resumo da ficha: uma linha por assunto, com o botão que abre a janela dele
    cities_panel.gd  a tabela das cidades: busca, filtros por país e cultura, totais
    calendar_panel.gd janela dos calendários locais: os cadastrados e o formulário de um novo (com a primeira era)
    diplomacy_card.gd, diplomacy_legend.gd  a diplomacia de um país (na página Relações da ficha) e a legenda do mapa por relação
    chronicle_panel.gd a crônica: a tabela com filtros, o acontecimento aberto e o formulário dele
    countries_panel.gd a tabela dos países, com busca e totais
    window_bar.gd    a barra de título que faz de um painel uma janela solta (arrastar, esticar, minimizar, devolver ao lugar, fechar)
    data_table.gd    a tabela das janelas: ordenar pela coluna, cor, botões por linha
    date_field.gd    dia, mês e ano do calendário universal num campo só
    presence_panel.gd camadas e escopo do mapa de presenças (a ficha aberta ou todas as entidades)
    territory_panel.gd a barra do modo pintar território (pincel, balde, borracha, raio, "só em terra", área, Terminar)
    time_bar.gd      placa da data (topo, à direita) e janela do calendário: data, pausa, velocidade, avanços, consulta
    legend_panel.gd, ui_kit.gd
scenes/main.tscn   Main e o Hud (os painéis); a vista 3D é criada em código pelo GlobeView
shaders/globe.gdshader  camada de imagem ou altitude calibrada, com o relevo na iluminação
shaders/globe_tile.gdshader  um bloco da pirâmide; "natural" repinta a água e o grão fino como o globo
shaders/brush.gdshaderinc    círculo de prévia do pincel; lê o parâmetro global "brush" (project.godot, shader_globals)
shaders/experimental.gdshaderinc  o satélite experimental (tools/build_experimental.py, rios de tools/build_indexed_rivers.py)
shaders/natural.gdshaderinc  água do mar pela profundidade e grão fino sintetizado, comuns ao globo e aos blocos
tools/build_tiles.py    imagem equiretangular grande -> pirâmide de blocos de 512 px (data/evron/tiles/<nome>/)
tools/import_maps.py    mapas.zip -> data/evron/ (PNGs + altitude em metros); roda uma vez
tools/build_natural.py  cor natural em 8K (natural.png) a partir de vegetação, biomas, clima, solos, rochas, vulcanismo,
                        bacias endorreicas, lagos e rios; limites interiores com ruído na esfera (semente fixa), costa com
                        um warp próprio mais fino (baías e pontas, sem deslocar a geografia em larga escala).
                        O mar não é pintado ali: o shader o pinta pela profundidade ao vivo, com brilho do sol e
                        detalhe procedural abaixo de 6 km que aparece só de perto
tools/build_natural_tiles.py  a mesma cor natural, em 16K e com mais uma oitava de grão fino, na pirâmide de blocos
                        (tools/build_tiles.py): perto da câmera substitui o grão sintetizado na tela por mais grão de
                        verdade; os dados do Gleba não têm mais detalhe que 9,77 km, então isso não é dado novo
tools/build_rivers.py   rios com largura em metros: rede pelas linhas de fluxo do Gleba (que têm a largura de um vale,
                        9,77 km), linha central suavizada e o vetor até ela em cada texel de 8K; o shader desenha o rio
tests/             shot.gd (executor) + suites/ (uma por assunto); core_suite roda sem os mapas (CI)
Evron.csproj       o projeto C# (Godot.NET.Sdk); .github/workflows/ci.yml compila e roda a core_suite
docs/calibracao/   calibração dos mapas do Gleba (JSON, PDF e os scripts que a reproduzem)
```

## Dados

- **Fonte:** `mapas.zip` (Gleba 0.3.5). Não é alterado nem versionado. `python tools/import_maps.py <zip>` copia os
  PNGs para `data/evron/` (fora do git, com `.gdignore`: o Godot não os importa nem comprime) e converte
  `Elevation GrayScale.png` em metros com a calibração (mar no pixel 32767, de −13.500 a +9.103,4 m).
- **Altitude em float32:** em float16 o passo passaria de 4 m acima de 4 km, o que a edição de terreno não pode perder.
- **Convenção de coordenadas** (código e shader): `dir = (cos lat · sin lon, sin lat, cos lat · cos lon)`;
  mapa equiretangular com `u = lon/360 + 0,5` e `v = 0,5 − lat/180`. Longitude leste positiva.
- **Precisão:** `Vector3` do Godot é float32. Distâncias usam `atan2(|a×b|, a·b)`, não `acos`, que erra quilômetros
  em distâncias curtas. O núcleo C# faz as contas em `double` como o GDScript (que só tem `float` de 64 bits): com
  isso o porte deu o MESMO terreno, bit a bit, em 10 pinceladas de todos os modos.

## Mais de um mundo

- O Evron usa `data/evron/` e `user://evron_world.*`. Cada outro mundo é uma pasta `user://mundos/<pasta>/` com a altitude, o `mundo.json`
  (nome, origem e `id`), o banco, o relógio e as cópias. `Main._open_world` escolhe tudo junto, antes de ler qualquer mapa: o banco guarda
  o relevo editado como blocos **por cima da altitude de base**, e sobre outra base eles não fariam sentido.
- `id` é o SHA-256 da altitude. `EvronMaps.open_world` o confere ao abrir; se não bate, abre o Evron e avisa.
- O manifesto do `.world` leva esse `id` em `base`, e `CheckWorld` recusa importar sobre outro planeta. O Evron continua exportando no
  formato 1; os outros mundos, no 2, que os programas antigos recusam.
- `EvronMaps.has_layer` tira do menu as camadas que o mundo não tem; `Main.set_layer` cai na Altitude.
- `tools/importar_planeta.py` cria um mundo a partir de um PNG de altitude em 16 bits (World Orogen). Menu Mundo → Abrir outro mundo.
- `scripts/world/PlanetGenerator.cs` (fase 1) devolve a altitude a partir de uma semente: placas, crosta, bordas e detalhe (fase 1); `PlanetErosion.cs` esculpe os vales, faz os lagos e a captação (fase 2), e saem
  também `Landmask.png`, `Waterflow.png` e `Waterbodies.png`, no mesmo código de cores do Evron.
  `tools/gerar_planeta.gd` grava cada semente como um mundo. Mudou o resultado do algoritmo, sobe `Version`.
- `PlanetClimate.cs` (fase 3) calcula temperatura, chuva, Köppen, correntes e vento da altitude e dos lagos, com três controles (temperatura, umidade, inclinação do eixo). Vento, chuva e gelo no mar têm um mapa por mês e seguem a data do mundo. Desde a versão 3 a chuva do relevo decide quanta água cada rio leva.
  Ajustado com o relevo do Evron contra o Gleba: mesmo grupo de Köppen em 73% da terra, correlação da chuva 0,71 (0,59 em janeiro, 0,69 em julho), erro médio de temperatura de 2,6 a 2,8 °C. Vento e correntes aparecem em linhas animadas (`scripts/view/FlowLines.cs`, `shaders/flow_lines.gdshader`). `gerar_planeta.gd --clima <pasta>` refaz só o clima de um mundo.
- Satélite dos planetas: `PlanetSatellite.cs` (as contas de `build_natural.py` e `build_rivers.py`, que continuam sendo os do Evron; mudou uma regra lá, mude aqui). `planet_writer.start_satellite` roda numa thread sem esperar; o `main` confere a cada 2 s, refaz o menu de camadas e avisa. `satelite.pendente` na pasta faz recomeçar se o programa fechar no meio.
- Relevo 3D (Sobreposições): o vertex shader do globo sobe a terra (`relief_3d`), e `PlaceLayer.lift`, as linhas de vento e `GlobeView.pick` acompanham. O terreno e o mar são desenhados em pedaços de 16×16 quadros (`ReliefChunks`), com o mesmo material: cada pedaço fica com um ponto a cada 10, 20, 40 ou 80 km conforme o erro que a malha grossa teria na tela, e a borda encosta no vizinho mais grosso. Nos planetas gerados, `ReliefBed` ajusta só o desenho: o chão sob os rios só desce até a foz e os lagos ficam planos. Os blocos de alta resolução somem enquanto ligado. A rosa dos ventos (`scripts/ui/compass_rose.gd`) mostra o norte e volta a ele.
- `PlanetGeology.cs` (fase 4) deriva biomas, rochas, províncias, vulcanismo, solos e vegetação das placas, da altitude e do clima, nas cores dos mapas do Gleba. Não mexe na altitude.
- Desde a versão 5 do gerador há cordilheiras de sub-placa (`Stream` 8), arquipélagos (`Stream` 9) e bacias escavadas depois da erosão para os lagos (`Stream` 10). Mundos de versões anteriores não têm essas serras no relevo, e a geologia refeita neles as ignora. shortcut: as ilhas de ponto quente não ganham rocha vulcânica; marcar quando os recursos precisarem.
- `PlanetMinerals.cs` calcula as jazidas de um mundo pronto (69 minerais em 25 tipos) e, com `PlanetProduce.cs`, lavouras, criações e outros recursos, e as rochas com minério espalhadas pela terra (regras em `docs/recursos/jazidas.md`). `RegistryMinerals.cs` as grava como pontos de recurso (origem `importada`), uma vez só: num planeta novo, na primeira abertura (`minerais.pendente`); num já criado, pelo botão da janela Recursos, que Ctrl+Z desfaz. shortcut: o modo Recursos desenha até 400 lugares, os maiores primeiro.
- `planet_writer.gd` grava o mundo, para o comando `gerar_planeta.gd` e para a janela Mundo → Abrir outro mundo → Criar planeta (`planet_dialog.gd`, numa thread, com prévia e cancelar).
- A exportação `.world` de um planeta leva os mapas em `maps/` (formato 3); importar cria um mundo novo, sem trocar o aberto.
- Ainda não: exportar esses mundos pelo menu (a pasta `.world` não leva os mapas) e raio diferente de 6.371 km.

## GDScript e C#

- O C# não expõe enums nem constantes ao GDScript; métodos e propriedades sim, com o nome do C# (`terrain.GetH(i)`,
  `terrain.Size`). Por isso o enum `Op` e os nomes dos modos ficam em `terrain_brush.gd`, na mesma ordem de
  `BrushKernel.Op`.
- O GDScript não infere o tipo de propriedade do C#: `var w: int = terrain.Size.x`, não `:=`.
- A altitude mora no C# (32 MiB): atravessar a fronteira a cada marca custaria uma cópia inteira.
- Precisa do Godot **.NET** (pasta GodotSharp ao lado do executável) e do .NET SDK 8; `dotnet build` antes de rodar.

## Fluxo

```
usuário --(menu)--> LayerPanel --layer_selected--> Main.set_layer --> GlobeMaterial.show_layer, LegendPanel
mouse --> Main._unhandled_input --> GlobeView.handle_input --> câmera; surface_hovered/clicked --> Main --> LayerPanel
```

- **Sinais para cima, chamadas para baixo.** Um módulo chama métodos de quem ele possui e avisa por sinal quem o possui.

## Como acrescentar algo

- **Nova camada:** uma entrada em `ui/map_layers.gd` (arquivo, grupo, legenda). `nearest: true` para categorias.
- **Novo painel:** um `PanelContainer` em `ui/` que só recebe valores e emite sinais; `Main` liga os dois lados.
- **Páginas da ficha:** `SheetPanel.PAGES` diz o nome e o tamanho de cada janela, e `page_windows` guarda os painéis. O conteúdo só existe com a janela aberta (`show_page`, `set_page_open`):
  montar as oito a cada leitura pesava. Quem usa `_fields`, `composition_form` ou `diplomacy_card` abre a página antes. Fechar a ficha fecha as páginas e tira a seleção.
- **Modo noturno** (Opções → Tela → Aparência): as cores da interface são variáveis do `UiKit`, e `UiKit.set_night(ligado, raiz)` troca a paleta e repinta o que já está na tela. Cor nova
  na interface usa uma variável do `UiKit`, não um valor solto: um valor fora da paleta não muda no escuro.
- **Nova janela solta:** o painel entra com `windows.add(chave, painel, título, tamanho, abrir_ou_fechar)` no `Main`, e o botão dela é uma linha em `TopHud.WINDOWS`; o `hud_controller.gd` escolhe o
  lugar, traz para a frente e fecha com Esc. Várias ficam abertas ao mesmo tempo. Uma tabela usa `ui/data_table.gd`.
- **Cor e letra:** saem do tema (`UiKit.map_theme`) e das constantes do `UiKit` (`INK` texto, `MUTED` apoio, `WARN_INK` aviso, `ACCENT` título); fundo claro, texto com
  contraste de 4,5 ou mais, letra de 14 para cima. Um botão principal por tela (`UiKit.primary`); todo botão tem nome, não só desenho. A Cinzel fica só nos nomes do mapa.
- **Nova constante:** no módulo que a usa, com o comentário do porquê do valor.

## Cadastros dos domínios (etapas 0 e 1 do plano `Plano_Dominios_e_Calendarios_Evron.pdf`)

- **SQLite pelo C#** (`Microsoft.Data.Sqlite` no `Evron.csproj`). O banco é um arquivo; o esquema vem de migrações em ordem
  (`Registry.Migrations`), cada uma numa transação, com a versão em `PRAGMA user_version`. Mudar o esquema = acrescentar uma migração,
  nunca editar uma antiga. Chaves estrangeiras ligadas. **Um banco de versão maior que a conhecida é recusado**: `Open` fecha a conexão, `IsOpen()` é falso e o
  `DomainHub` fica inativo (escrever num esquema desconhecido o corromperia). A connection string usa o `SqliteConnectionStringBuilder` (caminho com `;` ou apóstrofo abre).
- **Entidade:** ID inteiro estável, mundo (único por enquanto), um dos seis tipos (`cultura`, `pais`, `raca`, `etnia`, `idioma`,
  `religiao`) e resumo opcional. Só o nome é obrigatório. A data de criação é a **real**, não a do mundo.
- **Nomes** (`entity_name`): texto, papel (principal, alternativo, histórico, autodenominação, exônimo, oficial, popular, gentílico,
  etnônimo, denominação coletiva), idioma opcional e validade `[início, fim)`. O nome principal é o de exibição; os outros papéis mantêm
  gentílico, etnônimo etc. distintos mesmo com o mesmo texto. `Correct` troca a grafia sem história; `RenameAt(t)` é mudança
  histórica (o nome antigo vale até t e continua consultável por `NameAt` e por `Find`).
- **Vínculos** (`relation`): tipo, origem, destino, validade `[início, fim)`. Dirigidos, de muitos para muitos. Os tipos são dados
  (`relation_type`, com o tipo de entidade aceito em cada ponta, ou qualquer); o vínculo é recusado se o tipo não existe, se as pontas
  não servem ou se repete o mesmo vínculo em período sobreposto. O vínculo nunca copia a entidade: reutilizar é apontar para o mesmo ID.
- **Tempo:** segundos `int64` do relógio universal; `long.MinValue`/`MaxValue` = sem limite. Datas incertas, precisão e calendários
  locais ainda não existem (etapas 3 e 6).
- Em erro de uso o C# lança exceção; chamado do GDScript ela vira `ERROR` no log e a chamada devolve vazio (os testes conferem que nada foi gravado).
  Por isso o hub, depois de gravar um campo, relê o que ficou (`GetField`) e o painel mostra isso, não o que foi digitado.

### Fichas (etapa 4)

- **Campos como dados** (`field_def`, `field_domain`, `field_value`): um campo de texto por tópico das seções 4 a 9 do plano (62), semeado
  na migração 2 com a dica do plano. O tipo da entidade escolhe quais campos a ficha mostra. **Campo personalizado** (`AddField`) é o mesmo
  mecanismo: texto, número com unidade, escolha ou sim/não, aplicado a um ou mais tipos. Uma seção nova da ficha = linhas em `field_def`,
  não um painel novo.
- **Estados de vazio:** sem linha = não preenchido; `unknown` = desconhecido; `na` = não se aplica; `known` com número 0 = zero. Texto em branco
  volta a "não preenchido". Nada é convertido em silêncio (a vírgula decimal é aceita; texto que não é número é recusado).
- **A ficha** é um `Dictionary` único (`Registry.Sheet(id, t)`): nomes, etiquetas, campos com estado e valor, e vínculos nos dois sentidos com o
  rótulo certo de cada lado (`out_label` / `in_label` em `relation_type`). Campos vazios ficam recolhidos em "Adicionar informação".
- **Busca** (`Search`): nome de qualquer papel e época, sem diferenciar maiúsculas nem acentos (feita em C#, até 200 resultados), com filtros de
  tipo, etiqueta e vínculo; o resultado mostra o nome principal na data consultada e, se casou por outro, esse nome.
- **Duplicar** cria identidade nova (resumo, valores e etiquetas copiados; nomes alternativos não; vínculos só se pedido e só os em aberto).
  **Excluir** é correção de erro de criação: avisa quantos vínculos vão junto e apaga tudo da entidade. **Sociedade** (`CreateSociety`) cria país,
  cultura e/ou etnia ligados, que é o começo da ficha antiga; raça, idioma e religião não são criados.
- **Fluxo:** painel emite sinal → `DomainHub` chama o Registry → o hub devolve ao painel. Os sinais de edição (`name_changed`, `summary_changed`, `field_edited`) levam o **id da entidade da ficha em que
  se digitou**: se a ficha trocar enquanto o campo tem o foco (clique numa presença no globo), o texto vai para a entidade certa, não para a que acabou de abrir. Só mudanças estruturais (nome alternativo, etiqueta,
  vínculo, abrir outra ficha) refazem a ficha; editar campo não, para não tirar o foco de quem digita.
- **Desfazer e refazer** (`RegistryUndo.cs` + `edit/RecordEdit.cs`): entre `BeginRecord` e `EndRecord`, gatilhos **temporários** (criados ao abrir, em todas as tabelas menos
  as de pixels: `terrain_tile`, `territory_layer`, `territory_tile`) anotam cada linha inserida, alterada ou apagada com os valores antigos, sem passar por texto (o REAL volta bit a bit).
  `EndRecord` devolve um `RecordEdit` (ou null, se nada mudou), que vai na pilha comum; desfazer aplica o inverso da última para a primeira mudança numa transação e anota o
  inverso disso, que é o refazer. Assim editar, duplicar e excluir (com nomes, vínculos, presenças, estimativas e distribuições juntos) desfazem sem um comando por tabela, e o id
  volta o mesmo. O hub faz isso em `record(título, f)`: toda gravação da ficha passa por ele. Excluir um país ou uma subdivisão leva a pintura apagada no mesmo comando (`Batch`),
  e os comandos antigos que pintam esse cadastro ficam na pilha (só se chega a eles depois de desfazer a exclusão). Depois de desfazer ou refazer, o hub reabre o cadastro do
  comando (`set_meta("entity")`) ou fecha a ficha se ele não existe mais. Fora do registro ainda: tipos e campos (designer), regras, calendários, cor do país, o país criado pelo
  rascunho de pintura e a economia das cidades; as linhas do pincel de fronteira de um cadastro excluído não voltam com o desfazer.
- **Ainda não feito:** mudança de nome **com data** na interface (`RenameAt` existe no núcleo; falta o seletor de data); a "visão composta" completa da ficha antiga (hoje: criar a sociedade e navegar pelas relações, sem abas lado a lado); escolher registros existentes ao criar a sociedade; fontes e `property_version` para o restante dos campos; importação. Duas migrações paralelas em ramos diferentes precisam ser renumeradas ao integrar.

### Calendários locais (etapa 3)

- **O que é um calendário local aqui:** conserva os 12 meses e os 365 dias do universal (o `calendar.gd` da ramificação `calendario` continua sendo
  a única regra de dias e meses) e varia a **numeração dos anos** (eras), a **virada do dia** (`day_offset`: o mês e o ano viram junto), os **nomes
  dos meses** e o formato. Outra duração de ano ou outra sequência de meses é a etapa 7 do plano.
- **Cadastros** (migração 3): `calendar` (definição, confiabilidade `exata | aproximada | indisponivel`, fonte), `era` (marco em segundos
  universais, direção `up | down`, número do ano do marco), `calendar_era` (a era que o calendário usa em cada período, com prioridade) e `calendar_use`
  (entidade + calendário + finalidade civil/ritual/tradicional/administrativo/outro + validade `[início, fim)` + prioridade de exibição).
  Era e calendário são cadastros separados: vários calendários podem usar a mesma era. Um calendário serve a várias entidades e uma entidade usa
  vários; só se recusa repetir entidade + calendário + finalidade em períodos sobrepostos. Trocar o calendário civil numa data = `EndCalendarUse(t)`
  + novo uso começando em t (consulta antes e depois dá o vínculo certo, fim excluído).
- **Conversão** (`local_calendar.gd`, só funções sobre o `Dictionary` de `Registry.CalendarDef`): `to_local(def, t)`, `to_universal(def, era, ano, mês, dia…)`
  e `span(def, era, ano[, mês])`. O ano de uma era conta a partir do ano universal em que cai o marco (um marco no meio do ano faz do ano parcial o
  número `first`); "antes de" é uma era `down` com `first = 0`, válida até o marco; duas eras no mesmo instante: vale a de maior prioridade na ida e a volta
  é sempre exata. **Exato ou nada:** sem era válida, calendário indisponível, data inexistente ou fora da validade da era devolvem um status com o motivo
  e nunca um instante; data só com ano ou mês vira um intervalo (`span`), não um instante. Testado: ida e volta exata em milhares de instantes (inclusive antes
  da época), virada de dia, mês, ano e era.
- **Interface:** a ficha ganhou "Calendários" (data universal e, abaixo, a data local de cada calendário que a entidade usa, por prioridade; "Usar" liga outro).
  O botão "Calendários…" do painel de busca abre a janela para criar um calendário com a primeira era (nome, marco, numeração, direção, hora da virada e nomes
  dos meses). O formulário cria calendários com a era valendo **para sempre**: datas muito antes do marco mostram anos negativos; períodos de era e várias eras
  existem no núcleo e ainda não têm tela.
- **O hub segue o relógio:** `Main._on_clock_changed` chama `DomainHub.set_time(clock.shown())` (presente ou consulta). As datas escritas na ficha atualizam na hora;
  a ficha em si (nomes, vínculos e usos válidos na data) só é refeita por `tick()` se o conteúdo dela mudou (compara o hash do `Registry.Sheet` na data nova com o da ficha mostrada: um relógio andando sem cruzar nenhuma validade não reconstrói nada), no máximo 2 vezes por segundo e nunca com o usuário digitando ou com um menu aberto. A busca e o mapa também só se redesenham se o resultado mudou.
- **Ainda não feito:** editar ou apagar calendário e era; períodos de era e reformas na interface; calendários aritméticos (ano ≠ 365 dias), datas ambíguas
  por reforma e viradas locais por lugar (etapas 7 e seguintes); nomes de mês por idioma (hoje um conjunto por calendário); semanas; região do uso.

### Lugares, presenças e demografia (etapa 5)

- **Lugar** (`place`): nome, tipo (assentamento, região, local sagrado, natural, outro), `lat`/`lon` e `radius_km`: **0 = ponto; > 0 = área aproximada em disco**. É compartilhável: o mesmo lugar em duas fichas é o mesmo registro (a capital do país
  e a sede da religião). Distâncias pela esfera (`atan2`), então o disco atravessa a longitude 180° e cobre o polo.
- **Presença** (`presence`): entidade + lugar + função (capital, sede, origem, presença, centro cultural, lugar sagrado, território, reivindicação, outro) +
  validade `[início, fim)` + certeza. A **camada do mapa vem do tipo da entidade**: país = fronteira política, cultura = presença cultural, etnia = distribuição
  étnica, idioma = área linguística, religião = presença religiosa, raça = habitat. Nenhuma camada implica a outra; o território político de um país não vira a
  presença da cultura dele. Mudar a capital = `EndPresence(t)` + nova presença em t.
- **Estimativa** (`population_estimate`): o que se conta para o tipo da entidade (**habitantes** para país, **integrantes** para etnia/cultura/raça, **falantes**
  para idioma, **adeptos** para religião), num lugar e numa data: faixa `low..high` (iguais = exato) **ou** só um nível (baixa/média/alta), nunca os dois, e
  **nível nunca vira número**. Consulta em t devolve, em cada lugar, a estimativa mais recente com data até t: não projeta para trás nem para a frente.
  O idioma oficial segue sendo um vínculo (`idioma_oficial`); os falantes são outra informação, em outra base.
- **Distribuição** (`distribution` + `distribution_share`): a composição percentual da população da entidade-sujeito num lugar e data, por raça/etnia/cultura/religião/idioma,
  declarando `exclusive` (cada pessoa em uma só categoria) e `complete` (a lista traz todas). Regras: exclusiva + completa soma 100%; exclusiva não passa de 100% e,
  se incompleta, o resto é "desconhecido"; **não exclusiva não tem teto** (falantes de vários idiomas contam em cada um). O denominador (opcional) é a estimativa da
  mesma entidade, no mesmo lugar e data; com faixa numérica gera a faixa absoluta por categoria; sem ele (ou só com nível) fica só o percentual. É criada inteira e de uma vez:
  para mudar, exclui-se e recria-se. Excluir uma categoria a tira das distribuições e tira o "completa" delas.
- **Somas** (`SumEstimates`): recusa bases diferentes (habitantes, integrantes, falantes e adeptos não se somam entre si), lugares ou datas diferentes, só nível, uma
  estimativa só e a mesma entidade duas vezes. Entre entidades da mesma base só soma se as duas estiverem como categorias de uma distribuição **exclusiva** no mesmo lugar e
  data. Marginais (uma distribuição por raça e outra por religião) **não geram cruzamento**: não existe consulta que cruze, de propósito; cruzar exige um registro próprio (futuro).
- **No globo** (`view/place_layer.gd`, dentro da SubViewport, em `direção × raio × 1,0015`): cada área é um disco translúcido com aro e cada lugar um rótulo de tamanho fixo
  (★ capital, ◆ sede ou lugar sagrado, ● demais) com a função e as entidades; várias entidades no mesmo lugar dividem o rótulo e têm aros um pouco mais para dentro.
  Os menus de lugar da ficha mostram até 50 (os da própria ficha primeiro) e têm busca por nome, então qualquer lugar é alcançável; os nomes das presenças vêm no mesmo `SELECT`.
  O painel "Presenças no mapa" (esquerda, acima da barra de tempo) escolhe a ficha aberta ou todas as entidades e as camadas; a data é a do relógio.
- **O que se vê se seleciona:** `Main.select` fixa o ponto para os cadastros e chama `DomainHub.pick(dir, tolerância)`, que consulta as presenças visíveis (mesmas camadas e escopo)
  dentro do raio do lugar ou da tolerância (cresce com a altura da câmera, ao menos 40 km). Uma entidade achada abre a ficha (se já é a aberta, a ficha não é refeita: o que se digita nela fica);
  várias aparecem na lista de busca. **Nenhuma camada marcada = nenhuma presença** (a lista de camadas vazia no `MapItems`/`EntitiesAt` não significa "todas").
- **Na ficha:** "Presença no mapa" (lista com "Ver", que centraliza o globo; vincular lugar existente com função; **criar lugar no ponto fixado** com nome, raio e função),
  "População" (os números seguem o formato da ficha: `1.200` é 1200, `1,5` é 1,5, `2.000,5` é 2000,5; estimativas por lugar, na data mostrada: faixa, só nível, certeza; as composições lidas, com a faixa absoluta, o "desconhecido" e o aviso de lista incompleta).
- **Editar e mover um lugar** (`UpdatePlace`): na ficha, o ✎ de cada lugar abre nome, tipo e raio (Salvar) e **Mover no globo**: o próximo clique leva o ponto e, com ele, a área
  (o disco em volta); Esc cancela (`DomainHub.place_click` / `cancel_move`). O lugar é o mesmo em todas as fichas que o usam. **Duplicar** cria a cópia no
  mesmo ponto, ligada à ficha com a mesma função (`DuplicatePlace`); **Excluir lugar** o tira de todas as fichas com as presenças, estimativas e composições
  nele (`RemovePlace`). Tudo desfaz (`undo_suite`).
- **Composições pela ficha** (página População, "＋ Composição"): lugar (cidade ou região, com busca), dimensão, "Exclusivas", "Lista completa" e as categorias
  com o percentual; vale para a data mostrada, e o denominador é a estimativa da ficha nesse lugar e nessa data, se houver. O hub confere as somas antes de
  gravar e diz o que corrigir (`DomainHub.add_distribution`); o ✕ de cada composição a apaga. Ambos desfazem. Cada lugar tem a sua: a cidade e a região (uma área
  com outra fronteira) da mesma ficha mostram composições diferentes (`distribution_suite`).
- **Ainda não feito:** polígonos de fronteira, território
  administrado × reivindicado em desenho próprio e "percentuais por região" como camada; nomes alternativos e históricos de lugar; critérios numéricos configuráveis para os níveis
  baixa/média/alta; fonte da estimativa na interface; recálculo de estimativas por data (hoje cada uma é um registro).

### Fronteiras desenhadas ponto a ponto: removidas

Os contornos em polígono (`place_vertex`) saíram em favor das áreas pintadas. A migração 18 apaga as regiões desse tipo **e os
vínculos, estimativas e distribuições presos a elas**, em qualquer mundo aberto ou importado. A tabela ainda nasce na migração 5
(migrações antigas não mudam). Fronteira se faz pintando (abaixo), inclusive com a ferramenta Fronteira.

### Território pintado (a camada política por pixel)

Alternativa ao contorno por pontos para o **mapa político**: o país é uma mancha de cor que preenche o mapa, como em jogos de estratégia. As outras ideias (províncias e traço livre)
e o raciocínio de cada método estão em `docs/alternativas-fronteiras.md`.

- **Dado** (`Territory.cs`): um `ushort` por pixel na grade da altitude, o id do cadastro do **país** dono (1 a 65535; 0 = ninguém), no formato RG8 que a GPU lê. Um dono por pixel: **sem fresta e sem sobreposição**, a
  borda nasce onde duas cores se encontram, e ilhas, buracos e países enormes saem naturais. A camada é gravada em `territory` (migração 6), numa linha só, **comprimida** (deflate; um mapa quase vazio cabe em centenas de KB),
  ~1,5 s depois da última edição e ao fechar. A **cor** de cada país é a coluna `entity.color` (RGB), automática (passo de matiz áureo pelo id: vizinhos tendem a ser bem diferentes) enquanto o autor não escolhe.
- **Pincelar** (`Territory.Dab/End/Fill/ClearOwner`): o disco do pincel é o do terreno (`Terrain.DiskInto`: pela superfície, atravessa 180° e cobre o polo). Pincel dá o território ao país da barra e **toma** o de outro país
  (conquista); **borracha** só apaga o território do país da barra (nunca o do vizinho); **balde** preenche a região conectada de mesmo dono (e mesma terra/água) clicada; **"só em terra"** pinta só onde a altitude é ≥ 0, então a costa
  do país segue a costa do mapa. Cada pincelada, balde ou "apagar tudo" é **um comando** (`TerritoryEdit`, 8 bytes por pixel) na mesma pilha de desfazer do terreno (Ctrl+Z / Ctrl+Y). A área em km² pesa cada linha pela largura real
  dos pixels (perto do polo eles são estreitos) e é guardada até a próxima edição.
- **Interface:** na ficha de um **país**, a seção "Território" mostra a área, o seletor de cor (a prévia vai para a paleta enquanto o seletor está aberto; ao fechar, grava), **Pintar território** e **Apagar território**.
  "Pintar território" abre a barra (canto inferior direito): Pincel, Balde, Borracha, raio, "Só em terra", área e Terminar (Esc). Com o modo ligado, o **botão esquerdo pinta** (o do meio move o globo e o direito muda o ângulo) e o anel do pincel aparece sob o mouse;
  escolher uma ferramenta de terreno sai do modo. O painel "Presenças no mapa" liga e desliga a camada pela caixa "Fronteira política", e o **clique no território seleciona o país dono do pixel** (abre a ficha).
  Excluir o país apaga o território dele; um país sem cor na paleta (alfa 0) não é desenhado.
- **No shader** (`political.gdshaderinc`, usado pelo globo e pelos blocos): parâmetros globais `political_map` (RG8: dono = r + 256·g), `political_palette` (256 × 256: cor do país de id por `(id & 255, id >> 8)`) e `political_on`,
  escritos por `GlobeMaterial`. A cor do país cobre o território (55%, o relevo continua aparecendo) e uma **linha escura** marca onde dois países se encontram. A borda é **suavizada**: cada ponto olha os 4 pixels em volta e fica com
  o dono de maior peso bilinear (no lugar de degraus, diagonais), e a linha vale onde o segundo colocado é outro país e a disputa está quase empatada. Resolução da borda = a da grade (~9,8 km por pixel).
- **Fronteiras naturais** (`TerritoryNatural.cs`, etapa 1 de `docs/mapa-politico.md`): na barra, **Crescer este país** / **Crescer todos** (Dijkstra na grade, distância real na esfera; o atrito por km sobe com
  declividade, altitude, rio grande do Gleba ou do pincel Vales e mar; só ocupa terra sem dono, a partir do território e da capital) e **Assentar fronteiras no relevo** (watershed numa faixa de 60 km: a divisa vai
  para a crista ou o rio). Tudo é comando com desfazer. Nos mapas reais, 13 capitais crescem em ~1 s (`paint_suite` com a cena).
- **Mapa político** (camada "Mapa político", `globe.gdshader` modo 4; etapa 2 de `docs/mapa-politico.md`): a cor de cada país em tom de mapa sob um
  sombreado com luz fixa do noroeste (não o sol: a cor vai na emissão), o mar pela profundidade ao vivo, halo e anéis junto à costa e a linha de costa,
  da textura `coast_map` (`Terrain.CoastImage`, RGH: km até a costa e lago), recalculada fora da pincelada e só com a camada na tela. Em todas as
  camadas a fronteira vota com B-spline cúbica 4×4 (`political_owner`): curva, com largura constante em pixels de tela.
- **GPU:** a camada inteira (16 MiB) volta à GPU, no máximo 10 vezes por segundo durante a pincelada e uma vez ao soltar (como a altitude).
- **Dividir** (botão "Dividir" na página Território de país, província ou município; `TerritoryEditor.start_split`): abre o pincel de fronteira no modo de dividir. Uma
  linha de borda a borda (a mesma regra do "traço vira a fronteira") tira um lado, e esse lado vai para um cadastro **novo** do mesmo tipo (`Registry.SplitCopy`:
  identidade copiada, como Duplicar, e os vínculos de saída em aberto, como o idioma oficial ou o país de uma província) em vez de ficar sem dono
  (`TerritoryBoundaryPlan.FreedOwner`). As referências ficam com o original: presenças (a capital), estimativas e quem aponta para ele. As subdivisões com mais da
  metade da área no lado que sai mudam de país (`Territory.OwnersMostlyFreed`); as cortadas pela linha são aparadas. Cadastro novo, vínculos religados e pintura são
  um desfazer só; "Outro lado" troca. Unir (o botão de unir da barra) é o caminho inverso e também não apaga o cadastro unido.
- **Reivindicação** (migração 23; nível `reivindicacao`, `Registry.ClaimLevel`): uma camada pintada própria, em que o dono do pixel é o **país que reivindica**. Ela
  se sobrepõe à soberania (a camada dos países) sem tirar nada dela. Na ficha do país, "Pintar reivindicação" pinta com as ferramentas de sempre; a seção
  Território diz quanto ele reivindica de quem e quem reivindica dele (`claims_of`). No mapa político, a caixa "Reivindicações" das sobreposições (e o fim de uma
  pintura) mostra a camada em **listras** na cor de quem reivindica, com os países na cor deles por baixo (`area_gray = 2` no shader). Excluir o país leva a
  reivindicação no mesmo desfazer. Limite: um pixel tem um só reivindicante (dois países reivindicando o mesmo lugar exigiriam uma camada por país). Ocupação e
  influência, que a proposta separa da soberania, ainda não existem; seriam outras camadas do mesmo tipo.
- **Ainda não feito (de propósito, para testar o método primeiro):** nome grande do país no centro, barra de população e ícones de cidades sobre o território;
  recalcular as camadas do Gleba que ficam desatualizadas; subir a resolução da camada (8K); a seleção por clique escolhe só o país (não a província); o desfazer não atravessa a exclusão de um país.

## Recursos (etapas 0 e 1 do plano `Plano_Recursos_Populacao_Economia_Evron_v1.pdf`)

- Contratos (unidades, identidade, geometria, proveniência, proteções, desfazer): `docs/recursos/contratos.md`.
- **Banco** (migrações 17 e 18): `resource_type` (só o nome é obrigatório) e `resource_occurrence` (`ponto` ou `area`). A pintura de
  cada recurso usa `territory_layer`/`territory_tile` no nível `recurso:<id>`. Nada ambiental limita onde colocar. Tudo é `manual`
  e `narrativo`: ainda não há cálculo.
- **Desfazer:** `ResourceEdit` (linha antes e depois) e `TerritoryEdit` (pintura), na pilha comum.
- **Tela:** botão "Recursos" na barra de cima (`ui/resource_panel.gd` + `app/resource_controller.gd`). Com um recurso escolhido, o
  mapa mostra a camada dele (um de cada vez) pelo `TerritoryEditor`, sem as ações de país; fechar o painel volta ao mapa anterior.
  Os pontos e os nomes das áreas são um segundo `PlaceLayer`. Trocar de mapa no meio de uma pintura a encerra.
- **Geração (etapa 2, migração 19):** a aba "Gerar" do painel. A regra combina superfície, classes de rocha (`Bedrock.png`),
  grupos de Köppen (`Clima.png`), árvores (`Vegetação.png`), riqueza do solo (`Soil Richness.png`, confiança baixa), altitude e
  declive (do terreno, com as edições). Centros agrupados por ruído de ~600 km; manchas crescem só nos candidatos. Os seis modelos
  de `ui/generator_panel.gd` são pontos de partida, não conteúdo do mundo. Não há mapa de minério. Proteções em `contratos.md`.
  Os parâmetros dos modelos não foram calibrados.
- **Aptidão e perfis:** uma regra pode ter indícios com peso; a aptidão é a soma (até 100), com um mínimo. Sem indícios o resultado
  é o da versão 1. Os quatro perfis (cobre, estanho, ferro, sal) estão em `ui/resource_profiles.gd`, com as fontes e os limites em
  `docs/recursos/perfis.md`. "Gerar todos" faz a prévia dos recursos com regra e aplica num desfazer só.
- **Menu:** duas telas. A lista (buscar, filtro por categoria, abrir, "＋ Novo recurso", "Gerar todos de uma vez") e o recurso com as
  abas "No mapa" (cada lugar abre na própria linha; o que se usa pouco fica em "Mais opções"), "Gerar" e "Editar". "Gerar" tem três
  passos: onde procurar (o modelo, com etiquetas do que ele procura, `GeneratorPanel.describe_rule`; as condições e os testes ficam
  em "Mudar critérios"), como preencher (cobertura ou manchas) e quanto há. A prévia mostra o que entra e o que sai, com Descartar e
  Aplicar presos embaixo, fora da rolagem. Sair da aba fecha a prévia e encerra a avaliação, salvando-a. Na lista, a prévia de
  "Gerar todos" toma o lugar dos recursos, com uma linha por recurso e os mesmos botões presos embaixo. Em "Editar", excluir fica
  desligado enquanto o recurso está no mapa.
- **"Por que aqui?"** (`ui/why_card.gd`): clicar numa sugestão da prévia mostra os sinais e a soma em palavras simples, com o botão
  de tirar ou devolver; numa sugestão aplicada, o botão do painel explica pela regra da geração dela. Fica fora da avaliação às cegas.
- **Testes do gerador na tela:** estabilidade (`Registry.RuleStability`) e avaliação às cegas (`app/blind_review.gd`).
- **Memória:** cada camada de recurso aberta fica carregada até fechar o programa (`shortcut:` em `territory_editor.gd`).
- **Ainda não feito:** proteção por campo; províncias geológicas, vulcanismo e bacias como condição; várias regras por recurso; quantidade, teor, conhecimento, direitos e
  exploração (etapa 3 em diante); percurso (linha) e referência a uma região; ver vários recursos ao mesmo tempo; abrir uma
  ocorrência a partir de uma ficha.

## Produção por perfis

- Contratos de tempo, estoque e reserva: `docs/recursos/contratos.md`.
- **Toda cidade tem economia** (`CityEconomyMigration`): `settlement` é a linha da economia de cada cidade (trabalhadores, alcance), criada
  sozinha por `SyncCityEconomies` (fora do desfazer). Os trabalhadores seguem a % do mundo (`economy_setting`), a % da cidade (`work_pct`)
  ou um número digitado (`work_manual`). Fome e “lugar solto” só contam cidades com algo do autor ou histórico.
- **Banco:** `settlement`, `resource_type.per_person` e `.renewable`, `profile` +
  `profile_good` + `settlement_profile`, `activity` (bem + pessoas; `profile_id` nulo = posta à mão), `stock_movement` (o histórico do
  estoque), `production_run` (os meses feitos) e `production_result` (o que cada atividade fez e por quê).
  `resource_occurrence.reserve` é o tamanho da jazida: diz quanta gente cabe nela (nos cristais azuis, a quantidade que há).
- **Cálculo:** `RegistryProfiles.Distribute` reparte a gente entre os bens possíveis; `RegistryProduction.Produce` produz pessoas ×
  `per_person`; no que não se renova, vezes o rendimento da jazida, que cai com gente demais e com o que já saiu, na mesma transação em que registra o mês.
- **Receitas:** saíram na migração `NoRecipesMigration`, que converte perfis e atividades para bens.
- **Tela:** botão "Economia" (`ui/settlement_panel.gd` + `app/production_controller.gd`, que também é o módulo do relógio): lista das
  cidades (também se abre pela ficha do país e pelo clique na cidade no globo), a cidade numa página só, produzir um bem à mão, perfis e aplicar em lote, totais por país e demografia. A quantidade de cada
  ocorrência, a produção por pessoa e o renovável se definem no painel Recursos.
- **Migração 21** (`RegistryDetails.cs`): categorias e unidades; detalhes, validade e política das ocorrências; quem conhece; direitos;
  divisão por país; renovação (`occurrence_state`); o relevo de cada geração (`resource_generation.terrain_hash`).
- **Cópia antes de migrar:** ao abrir um mundo de versão anterior, `Registry.Open` grava `<banco>.antes-v<N>` antes de mudar o esquema.
- **Ainda não feito:** os itens do fim da seção "Tempo e produção" dos contratos; proteção por campo; percurso e referência a região;
  efeitos declarativos de recursos fictícios; cálculo em segundo plano.

## Testes

```
dotnet build
godot --headless --path . -s tests/run_suite.gd -- tests/suites/core_suite.gd   (sem os mapas: o que o CI roda)
godot --path . -s tests/shot.gd -- <pasta_das_capturas>                         (tudo, com janela e capturas)
godot --path . -s tests/demo_janelas.gd                                         (experimentar as janelas num mundo inventado, só na memória)
```

- As suítes com cena dividem uma instância do programa, nesta ordem (`shot.gd`): cada uma parte do estado da anterior.
- Os pincéis das suítes com cena andam por eventos de mouse simulados; com o mouse de verdade sobre a janela, eventos
  reais entram junto e as capturas mudam. Para comparar resultados, use as suítes sem cena.

## Blocos (pirâmide de níveis)

- Nível z: 2^(z+1) × 2^z blocos de 512 px; o relevo de 16K tem os níveis 0 a 4 (682 blocos, 19 MB em JPEG).
- A cada quadro, uma árvore de quatro filhos a partir dos 2 blocos do nível 0 escolhe, por região visível, o nível
  em que 1 texel ≈ 1 pixel da tela. Blocos atrás do horizonte saem. Um bloco só é trocado pelos filhos quando os
  4 já chegaram: nunca abre buraco. O globo de 4K fica ~10 km abaixo, tapando frestas entre níveis.
- Carga em threads (`WorkerThreadPool`), no máximo 4 texturas criadas por quadro, cache de 80 blocos (~105 MiB de
  vídeo; o efeito na janela de 1080p ainda precisa ser medido), o nível 0 nunca sai. Medido no autoteste: o nível 4 chega em ~150 ms; processo com 100–145 MiB de RAM (com o .NET; varia entre rodadas).
- A camada do globo tem mipmaps e é lida com `textureGrad`, usando as derivadas da coordenada deslocada meia volta
  onde o u salta (longitude 180°): de longe não cintila e não há costura. Camadas de categorias seguem sem mipmap.
- O "16K" do Gleba é o mapa de 4K ampliado 4× (sem detalhe novo). A pirâmide é a estrutura que vai receber o
  detalhe de edição, dados novos ou geração procedural.

## Edição do terreno

- Ferramentas: Navegar, Elevar, Rebaixar, Nivelar (puxa para a altura do ponto inicial), Suavizar (média 3×3) e
  **Montanhas** e **Erosão** (procedurais, ver abaixo). Controle de *Rugosidade* (quanto o ruído manda na forma).
  Com um pincel ativo, o botão esquerdo pinta, o do meio move o globo e o direito muda o ângulo. Ctrl+Z desfaz, Ctrl+Y ou Ctrl+Shift+Z refaz.
- O peso do pincel cai de 1 no centro a 0 na borda sem degrau; o disco é medido pela superfície da esfera, atravessa
  a longitude 180° e cobre os polos.
- **Montanhas:** soma ao terreno um ruído de cristas (ridged multifractal, 6 oitavas, cristas de ~20 a 320 km, com
  deslocamento de domínio para serpentear), calculado na posição 3D da esfera: sem emenda em 180° nem estiramento nos
  polos. A intensidade vale ×6 (1000 = picos de milhares de metros). A semente é sorteada a cada pincelada: as marcas
  de uma mesma pincelada se somam (a crista cresce), outra pincelada cria outro relevo; `seed_value` fixo repete o
  mesmo relevo (testes). O ruído medido vai de −0,67 a 0,92 (mediana 0,3) e é normalizado para essa faixa.
- **Montanhas só somam** (`max(0, crista)`): vale = sem mudança. Antes os vales eram negativos e criavam água no
  meio do continente (teste `edit_suite`: nenhum pixel baixa e nenhum vira água).
- **Elevar/Rebaixar/Nivelar** usam fBm (colinas, ~100 km) pela rugosidade; **Erosão** é térmica (conserva massa,
  ângulo de repouso 150 m entre pixels, 3 passadas por marca). Ruídos em `edit/TerrainNoise.cs`.
  Estudo completo e limites no cofre: *Pincéis Procedurais de Terreno*.
- **Vales** (erosão hidráulica): escoamento D8, captação acumulada de cima para baixo, entalhe ∝ raiz(captação − 1) ×
  desnível (espigão não entalha), sedimento que desce o rio e deposita onde achata (poço retém 60%; ~74% do material
  entalhado fica no disco, ~26% sai). Os pixels do tronco principal com captação ≥ 0,8% da região pintada, marcados ao soltar o mouse viram **rio**,
  guardado em `Terrain.R` (byte por pixel, desfaz junto com a altura) e desenhado em azul por cima de qualquer camada
  (`river_paint` em relief.gdshaderinc). A água é roteada sobre a altura suavizada (5×5) para não
  prender em platôs, e acumulada na região de toda a pincelada: o rio é contínuo ao longo do traço (teste: trecho
  conectado de 46 pixels, ~200 km). Limite: onde o relevo do Gleba é plano e em degraus, o rio ainda se interrompe.
- **Mar continua mar:** o sedimento dos Vales não levanta um pixel de mar acima de −1 m (o resto segue para o mar
  aberto). Antes, uma pincelada na costa criava ilhas (218 pixels num teste do `edit_suite`; `core_suite` também cobre).
- Custo no raio máximo (1000 km), C# contra o GDScript de antes: Elevar ~8 ms por marca (122), Erosão 68 ms (692),
  Vales 115 ms (2021) e 73 ms ao soltar o mouse (937). A primeira marca do programa paga a compilação JIT do C#.
- A altitude volta para a GPU no máximo 10 vezes por segundo durante a pincelada e uma vez ao soltar: ~2 ms para
  copiar as linhas mexidas para a imagem e ~10 ms para enviar a textura inteira (32 MiB).
- O histórico guarda 12 bytes por pixel mexido (índice, antes, depois) e para no teto da pilha (4% da RAM, entre 48 e
  256 MiB): os comandos mais antigos saem.
- O que muda com a edição: a camada Altitude, o relevo na luz de todas as camadas, a cor do mar no satélite
  experimental e a leitura do cursor. As imagens do Gleba (clima, biomas…) **não** mudam: são derivados que ficam
  desatualizados até haver recálculo (a proposta pede para marcá-los).
- **Gravação** (`RegistryTerrain.cs`, tabela `terrain_tile`): só os blocos de 64 × 64 pixels mexidos (`Terrain.EditedTiles`) vão ao
  banco do mundo, numa transação, no salvamento automático (fora de uma pincelada), ao fechar e antes de exportar ou importar. Ao abrir,
  `LoadTerrain` confere todos os blocos (mesma grade, tamanho válido) antes de aplicar algum; se um falhar, nada é gravado por cima
  do relevo salvo nessa sessão. É o estado atual: o relevo não tem validade no tempo (consultar o passado não muda o terreno).

## Costa, lagos e biomas (aceite A02)

- **Costa:** os pincéis **Terra** e **Mar** da barra do relevo (`BrushKernel` Op.Land/Op.Sea, no fim do enum) viram o miolo do pincel (peso ≥ 0,5) em
  terra baixa (+5 m) ou mar raso (−50 m); o que já é terra (ou mar) não muda de altura. São edições do relevo: desfazem, gravam em `terrain_tile`
  e a costa do mapa político é recalculada como depois de qualquer pincelada.
- **Lagos:** uma camada pintada `lago` só com as edições (1 = lago, 2 = seco; 0 = como no Gleba, então a borracha devolve o original).
  `Territory.UseAsLakeEdits` a liga ao terreno: `Terrain.IsLake` (água, costa, fronteiras naturais) consulta o Gleba com as edições por cima, e
  `gpu_sync` recalcula a costa quando a camada muda.
- **Biomas:** uma camada pintada `bioma` de categorias fixas (as 12 da legenda do Gleba, `TerritoryEditor.DATA_LEVELS`). Na primeira vez ela é
  preenchida pela imagem `BiomasGleba.png` por cor exata (`Territory.FillFromColors`, vizinho mais próximo: **nunca interpola categorias**) e só vai
  ao banco depois de editada. Pinta-se com as ferramentas do território (pincel, balde, borracha, conta-gotas), sem "Não invadir".
- **Os mapas de imagem seguem a costa editada:** o Gleba não sabe da costa nova, então `Terrain.CoastChangeImage` (R8, calculada junto da costa:
  255 = virou terra, 128 = virou água, comparando com o mar do Gleba guardado no `Setup` e os lagos do Gleba; lago pintado e lago seco também contam) vai ao shader (`coast_change`), e nas camadas de imagem,
  na natural e na temperatura sazonal a linha terra × água vem da costa suavizada (não dos pixels de 10 km), a água nova vai pela profundidade e a terra nova, no satélite, numa cor de terra pela altitude e latitude (nos mapas de dados, um tom neutro: não há dado do Gleba). A máscara é lida também com mipmaps (`coast_change_soft`), então a área editada se funde ao resto. Os
  valores dos mapas (clima, solos...) não são recalculados.
- **Modo de mapa Bio** (coluna de modos, linha de cima): o mapa político no nível `bioma`, com todos os biomas da camada editável. O satélite
  ("Visão geral") passou para a linha Planeta.
- Na barra do relevo, na fileira dos pincéis: **Lagos** e **Biomas** abrem a lista do que pintar (`TerritoryEditor.start_data`); Terminar volta ao mapa
  dos países. Migração 23 (a da reivindicação) já aceita os níveis `bioma` e `lago`.
- **Alinhamento entre zooms** (`environment_suite`): 3.000 pontos ao acaso (com 180° e os polos) caem no mesmo pixel em todos os níveis da pirâmide
  (pelos limites com que o globo monta cada bloco), cada nível é o de cima dividido por 2 e o nível 2 é a grade de edição (`Terrain.PixelOf`); nos
  dados, a média 2×2 do nível 4 do relevo casa com o nível 3 sem deslocamento (a diferença cresce com 1 e 2 px).
- **Ainda não feito:** clima e solo como dados pintados (o mesmo mecanismo do bioma); o bioma ainda não é lido por nenhum cálculo (o gerador de recursos
  usa Köppen, rocha e vegetação do Gleba); recalcular os biomas depois de editar o relevo.

## Mapa plano, régua e lote (E2; A10)

- **Mapa plano** (botão "Plano" da barra de baixo, ou M): o mesmo globo desdobrado. A malha do globo é uma grade de lat/lon com UV equiretangular
  (`GlobeView._latlon_sphere`, costura em 180°) e o `globe.gdshader`, com `flat_map`, põe cada vértice em (lon · raio, lat · raio, 0); o fragmento
  continua lendo a direção da esfera, então todas as camadas (satélite, político, áreas, reivindicações, pincéis) são as mesmas. A câmera olha o plano
  de frente (`GlobeCamera.flat`: arrastar leva o mapa junto com o mouse, a roda dá zoom); `GlobeView.pick` acha o ponto no plano; lugares, rótulos,
  traços e nomes de país usam `PlaceLayer.at` / `GlobeView.world_of`, que dão o ponto da cena da mesma direção nos dois modos. O clique abre o mesmo
  cadastro (`map_suite`: projetar e clicar volta ao mesmo lat/lon, também em 180° e perto dos polos). Limites: no plano, os blocos de alta resolução
  ficam desligados (só o mapa de 4K) e uma faixa ou disco que atravessa 180° é esticado de um lado ao outro do mapa.
- **Régua** (botão "Medir"): cada clique acrescenta um ponto; a distância é a soma dos trechos pela superfície da esfera (`EvronGeo.distance_km`), e
  aparece no quadro do ponto fixado. Backspace tira o último ponto, Esc encerra. De um lado a outro de 180° no equador dá ~222 km, não a volta do mapa.
- **Lote** (busca): Ctrl ou Shift + clique marcam vários resultados; com dois ou mais, aparece a barra "N marcados" com "Etiquetar" e "Excluir marcados".
  Cada operação é um desfazer só (`DomainHub.batch_tag` / `batch_delete`; excluir leva o território de cada um).
- **Ainda não feito:** outras operações em lote (mudar um campo, vincular, mover lugares); a régua não guarda medidas; projeções além da equiretangular.
- **Resolução maior em blocos editáveis:** fora desta entrega, por decisão do autor (depende da resolução-alvo, decisão em aberto na proposta).

## Limites conhecidos (próximas etapas da E0)

- O globo usa os mapas de 4096 px (9,77 km por pixel no equador): de perto fica borrado; os blocos existem, mas o
  dado de 16K disponível não tem mais detalhe que o de 4K.
- Relevo e território têm versões por data (seção "Mapa por data"), mas não linhas alternativas (A07, fora desta entrega).
- As camadas são lidas de `data/evron/`, que não entra no export do Godot.
- Erosão e rios rodam na grade de 4K (9,8 km por pixel): um vale de verdade não cabe num pixel, e por isso o rio
  ainda se interrompe nos platôs em degraus do Gleba. O passo seguinte é a altitude em blocos editáveis (a mesma
  pirâmide), com a erosão rodando na resolução do bloco.
- A camada Relevo (16K, em blocos) é uma imagem pronta: a edição muda a luz, não a cor. A legenda a marca como
  desatualizada depois de uma edição, como as outras camadas do Gleba.

## Mapa por data (A06)

- **Relevo** (`RegistryTerrain.cs`, migração 25): `terrain_version(tile, t, data, recorded_at)`, um bloco de 64 px por data do mundo em que
  foi editado. `t` é a data do acontecimento (o presente em que se editou); `recorded_at`, quando foi gravado. O estado numa data é, em cada
  bloco, a última versão até ela; sem versão, o Gleba. As edições de antes da migração não têm data e valem desde sempre.
- **Gravar com a data certa:** só se edita no presente, então `Main.save_terrain` grava com `clock.now`. O relógio avisa antes de andar
  (`WorldClock.advancing`) e o pendente é gravado com a data de antes do avanço.
- **Consultar:** ao entrar numa data, `Main._show_terrain_date` grava o pendente e põe na memória o relevo dela (`ShowTerrainAt`); voltar
  ao presente devolve a última versão. O Gleba de cada bloco editado fica na memória (`Terrain.KeepBase`, guardado antes da primeira
  mudança ou ao abrir): só os blocos editados, 20 KiB cada.
- **Território e camadas pintadas** (`RegistryTerritory.cs`, migração 26): `territory_version(level, tx, ty, t, data, recorded_at)`, um tile
  de 512 px por nível e data (países, subdivisões, áreas culturais, reivindicações, biomas, lagos e recursos); tile que ficou sem dono grava
  um blob vazio. Os contornos do lápis de fronteira têm versão por data em `territory_bounds`. A data da gravação é `Registry.MapNow`,
  que Main mantém no presente; o relógio grava o pendente antes de andar. `TerritoryEditor.show_date` relê as camadas abertas na data
  consultada (os biomas sem versão na data são os do Gleba; o lago muda a água do terreno, e a costa acompanha) e, em consulta, `save`
  não grava nada.
- **Campos da ficha** (`RegistrySheet.cs`, migração 27): `field_value` ganhou `t` (o valor vale a partir dessa data) e `recorded_at`; o
  vigente numa data é o último até ela, e apagar grava `unfilled` a partir da data. A ficha lê e grava na data mostrada
  (`Registry.FieldTime`, que o DomainHub mantém); as regras leem o campo na data em que rodam. Assim o governo (`pais.governo`) e os outros
  campos mudam no tempo, como nomes, vínculos e população, que já tinham data.
- **Em consulta o mapa não se edita** (pincéis, pintura de território, desfazer e refazer): editar o passado é uma linha alternativa (A07).
  `Main.refuse_map_edit` avisa na barra do tempo. Os cadastros continuam editáveis na data mostrada, como antes.
- Teste: `history_suite` (com a cena; avança o relógio, por isso roda por último): relevo, território e lagos por data, o A06 inteiro
  (governo, população e relevo em datas distintas) e fechar e reabrir o banco.

## O mês do mundo: produção e população (migrações 34 a 36)

Plano e etapas: `docs/recursos/plano-producao-populacao.md`. Valem as etapas 1 e 3; ingredientes e cultura vêm depois.

- **Comércio** (`RegistryTrade.cs`, tabela `trade`, v35): `PlanTrade` acerta as trocas de comida antes da produção, porque quem vende planta a
  mais; `SettleTrade` grava quem mandou o quê e o pagamento em minério. No estoque, a comida trocada entra na linha única do mês. As rotas do mês
  mostrado saem de `TradeRoutes` e são desenhadas por `PlaceLayer.show_routes`.
- **Moeda** (`RegistryMoney.cs`, v36): `SettleTrade` devolve as rações vendidas sem minério em troca e `MintSales` as grava como dinheiro em
  `money_month`, com o país e a escolha dele (`money_policy`, com data) daquele mês. Os saldos são somas de `money_month` e `treasury_entry`; por isso
  `Prune` não toca neles. A tela é o cartão `money_card.gd`, na ficha do país.
- **Uma transação por mês** (`Registry.RunWorldMonth`, em `RegistryEconomy.cs`; motores `producao-4` e `demografia-2`): trabalho → produção →
  comércio → consumo → população. Só entram cidades com população em número; nas outras rodam só as atividades delas.
- **Terra** (`FillLand`): cada pixel ao alcance (`settlement.reach_km`) é da cidade mais perto; soma área × densidade × fator do bioma (mar e
  lagos têm fator próprio). A colheita rende menos por camponês conforme a terra enche (`Harvest`). Não há teto de população: falta comida.
- **Trabalho** (`PlanCities`, `Distribute`): atividades à mão ficam; depois os camponeses bastantes para comer e guardar; o resto se divide entre
  serviços e os perfis da cidade. Sem perfil, uma parte pequena vai para o perfil "Mineração das cidades", criado uma vez e editável.
- **Comida:** bem reservado `good_id = 0` (1 ração = 1 pessoa por mês), fora do catálogo. `comida_bem` cobre a falta, se escolhido.
- **População** (`LiveMonth`): nascimentos = P·natalidade/12·(parte da comida que houve); mortes = P·mortalidade/12; fome = P·mortalidade por
  fome/12·(parte que faltou). `population_group` guarda a gente por ocupação (cultura e religião vazias = desconhecidas, sem efeito ainda).
- **Tabelas:** `city_month` (trabalho e comida), `population_group`, `regrowth` (renovação por mês, para desfazer) e `stock_balance` (saldo de
  hoje, mantido por gatilhos; o de uma data desconta o que veio depois). Detalhes ficam dois anos (`Prune`).
- **Parâmetros** (`demography_param`): os não gravados valem o padrão do código. Mudar um não refaz os meses já calculados.
- **Semente:** a fração de cada número vira 0 ou 1 pessoa por um sorteio SplitMix64 de (semente do mundo + mês + cidade); a semente é
  `WorldClock.derived_seed("demografia")` e a versão vai para `clock.models`. Mesma semente e versão = mesmos números.
- **Resultado:** a estimativa exata da cidade no fim do mês (fonte `demografia`) e o registro (`demography_run`, `demography_result`).
  `CityReport` diz em frases o que houve (ainda sem tela).
- **Fixação (A09):** uma estimativa do autor (outra fonte) dentro do mês prevalece; o modelo registra o que daria (`fixado`).
  **Desatualizado:** o ponto de partida mudou depois do cálculo, ou há agora uma fixação no mês (`DemographyStale`).
  **Recalcular** (`DemographyController.recompute`): `ResetWorld` apaga do mês em diante produção, consumo, renovação e população, e o
  controlador refaz mês a mês até o presente (o calendário é do GDScript). Valem as escolhas de hoje (perfis, atividades). Intervenções e
  números do autor ficam; meses dos motores antigos não são refeitos.
- **Relógio:** `production_controller.gd` é o módulo (passo de 1 dia; calcula na meia-noite do dia 1, por `DemographyController.run_month`). Os meses não têm desfazer:
  são histórico, como a produção.
- **Tela:** Economia → Demografia (`settlement_panel.gd`, tela `demografia`; o `production_controller` a preenche): cada cidade com a
  população na data mostrada e o último mês, com "Por quê?" (a explicação gravada); o aviso de desatualizado com "Recalcular desde
  então"; e, recolhidos, os parâmetros (o bem de comida num menu). Mudar um parâmetro tem desfazer (pelos gatilhos dos cadastros).
  Tutorial: o passo "Demografia" no tutorial da economia.
- Testes: `demography_suite` (sem cena: comida, terra dividida, minas, grupos, repetição, fixação, desatualizado, mundo antigo) e `history_suite` (o mês pelo relógio
  e a tela, com a captura `demografia`).

## Calendário e relógio (etapas 1 a 3 do plano `Plano_Calendario_e_Mapas_Dinamicos_Evron.pdf`)

- **Calendário (versão 1, proposta do plano como configuração inicial):** 12 meses de duração usual, fevereiro com 28 dias
  sempre, ano = 365 dias = 31.536.000 s, dia de 24 h. O tempo oficial é um `int` de segundos desde 1º de janeiro do ano 0,
  00:00 (época técnica). O `Time` do Godot não é usado: ele é gregoriano, com bissextos. Antes da época os instantes são
  negativos e a divisão é por piso (`Calendar.floordiv`), não a do GDScript, que arredonda para zero.
- **Narrativa em aberto:** ano inicial, era e nomes de eras **não** estão definidos. O programa abre no *cenário técnico de
  teste* (1º de janeiro do ano técnico 1, 00:00), identificado como tal; o número do ano não é fato da ambientação.
- **Presente × consulta:** `WorldClock.now` é o presente e só anda por avanço ou reprodução; `enter_view(t)` só muda
  `shown()`, a data que interface e camadas mostram. Consultar pausa a reprodução, recusa todos os avanços (decisão desta
  implementação: o presente nunca muda por engano) e não vai para o salvamento. `exit_view()` volta pausado.
- **Reprodução:** a velocidade é do mundo (segundos do mundo por segundo real: 1 min/s, 1 h/s, 1 dia/s), não `Engine.time_scale`.
  A fração de segundo sobra entre quadros (nada se perde com o quadro lento); um quadro conta no máximo 1 s real.
- **Avanços:** +1 hora, +1 dia e +7 dias são durações fixas; +1 mês conserva o dia e a hora (31 jan → 28 fev → 28 mar); +1 ano
  = 365 dias; "Avançar até" só aceita datas depois do presente e processa tudo o que vence no caminho.
- **Contrato dos módulos** (`WorldClock.register`): `step_seconds()` e `on_step(t)`. Os passos são múltiplos do passo contados
  desde a época, então 30 dias de uma vez e 30 × 1 dia chamam exatamente os mesmos passos. Eventos (`schedule`) disparam uma vez;
  no mesmo instante, eventos antes de módulos, cada grupo na ordem de cadastro/registro. O calendário **não** cria mortes,
  guerras ou colheitas: só avisa a passagem do tempo a quem a equipe ativar.
- **Salvamento:** `user://evron_world.json` (esquema 1, calendário versão 1): presente, fração, velocidade, eventos e o que já
  disparou. Não vai a consulta nem a pausa (abre sempre pausado) e reabrir **não** avança o tempo. Grava em `.tmp`, guarda o
  anterior como `.bak` e troca; se o arquivo estiver estragado, lê o `.bak`. Salva a cada comando, a cada 30 s e ao fechar.
- **Semente e versões:** `WorldClock.world_seed` (fixa, 1, no cenário técnico) e `models` (nome → versão) vão para o salvamento;
  `derived_seed(nome)` é um SHA-256 de semente + nome, estável entre execuções e versões do Godot (o `hash()` do Godot não promete isso).
  Ao abrir um mundo salvo com outra versão de um modelo, a barra avisa.
- **Ainda não feito (de propósito):** tarefas em blocos com progresso e cancelamento (nenhum módulo é pesado: a mistura sazonal é
  um uniform no shader); semanas, nomes locais de meses e fusos (precisam do dia da semana da época, decisão narrativa em aberto);
  estados históricos e edições datadas (etapa 6, plano próprio). A camada e o evento de `demo_module.gd` são de teste.
- Os testes (`calendar_suite`, sem cena; `time_suite`, com a barra) usam `main.save_path = ""` para não tocar no salvamento do usuário.

## Temperatura sazonal (etapa 4 do plano)

- `tools/build_temperature.py` (chamado por `import_maps.py`) converte `Temperatura Janeiro/Julho.png` em °C (float32,
  `data/evron/temperature_{jan,jul}_4096x2048.f32`) **antes** de qualquer mistura: T = −20 + 60·t pela escala magma, a mesma
  calibração do `build_natural.py`. Resolução de 0,24 °C; resíduo da calibração de Köppen de 0,5 °C. O valor −20,0 significa
  "−20 °C ou menos" (a escala satura: 7,0% do globo em janeiro e 5,9% em julho). Nenhum pixel ficou fora da escala.
- `world/seasonal_temperature.gd`: função pura da data. Âncoras: janeiro em 15 jan 12:00 e julho em 15 jul 12:00 (181 e 184 dias);
  `T = (1 − s)·Tjan + s·Tjul`, com `s` = `july_weight(t)`. Passa exatamente pelos dois mapas nas âncoras e não salta na virada do
  ano (testado). Repete-se todo ano: é referência sazonal, não clima de um dia, nem tendência de longo prazo.
- Na tela, o shader (`mode` 3) lê os dois mapas em °C, mistura com o uniform `season_july` e só então pinta com a escala magma;
  por quadro só muda esse número. A camada "Temperatura — sazonal (estimada)" segue a data exibida (presente ou consulta).
- O ponto fixado mostra valor, condição (**estimado**), data, origem e incerteza; uma referência cortada em −20 °C vira um limite
  ("≤ −X °C"). A leitura tem `CONSULTA` e o presente preservado ao lado quando se consulta outra data.
- Fora do plano desta etapa: chuva, umidade, vento, ondas (etapa 5). Comparar com o Average Rainfall só faz sentido com o modelo de chuva.

## Subdivisões (26/11/2026)

Para o autor há um tipo só, "subdivisão", em dois níveis, com o nome que ele der (estado, condado, ducado…). Por dentro os níveis
continuam sendo os tipos `provincia` (1º) e `municipio` (2º), cada um na sua camada pintada: nenhum cadastro nem pixel foi convertido.
O nome mostrado vem de `division_name` (`RegistryDivisions.cs`): o próprio da divisão; sem ele, o que o país dá ao nível; sem isso,
"Província" e "Município". Três ou mais níveis exigiriam camadas pintadas novas. Mudar uma divisão de nível ainda não existe.

As subdivisões se editam na janela Subdivisões do país (nome, nome do tipo, população, cor, pintar, excluir); a ficha própria
fica atrás de "Ficha completa". Escolher uma nos Registros, criá-la ou clicar nela na vista de subdivisões abre o país com a linha
aberta (`DomainHub.show_division`), e o mapa a destaca enquanto a linha está à vista.

**Não invadir** (caixa na barra do pincel, ligada por padrão): a pintura não toma o que é de outro do mesmo tipo, em país, subdivisão,
área ou recurso, novo ou existente (`Territory.SetTaken(camada, quem pinta)`), no pincel, no balde e no pincel de fronteira. Desligada,
pintar por cima conquista, como antes. Unir, importar PNG e assentar fronteiras são ações explícitas e não olham a caixa.

Uma subdivisão NOVA além disso não passa de quem a contém (`SetMask`). Sem lugar pedido, o primeiro traço decide (o país dali;
começando sobre uma divisão do 1º nível, dentro dela).

A árvore dos Registros, a lista de Divisões e as Regras usam `Registry.Outline` (todos os cadastros); `Search` continua em 200.

## Linhas de fronteira exatas (26/11/2026, etapa 1)

O mapa continua em 4096×2048 (~10 km por pixel), mas perto de uma linha do pincel de fronteira a TELA decide pelo lado da linha: só votam
os pixels do mapa do mesmo lado dela (`political.gdshaderinc`). Assim a borda sai em cima do traço, com cantos e bicos. As linhas já eram
gravadas com cada camada; `Territory.Walls` (`TerritoryWalls.cs`) as manda à GPU, simplificadas (tolerância ~300 m), num índice por
célula de 4×4 pixels, e `gpu_sync` refaz quando a pintura, as camadas à vista ou a prévia mudam. Só vale o trecho em que a linha ainda
separa o país de quem não é ele (de um lado há pixel dele, do outro nenhum, não importa quem pintou): pintar por cima, apagar e
desfazer cuidam disso sozinhos. Um país criado a partir do rascunho
recebe as linhas dele (`AdoptBoundaries`). Só de perto (menos de 0,6 pixel do mapa por pixel de tela).

Onde duas linhas correm juntas (a menos de 1,5 pixel e quase paralelas), vale só a mais nova: cruzar as duas daria "mesmo lado" e elas
se anulariam. Vale entre camadas também (país e subdivisão sobre o mesmo rio).

**O traço vira a fronteira** (`TerritoryRedraw.cs`, `PlanStroke`): um traço aberto cujas duas pontas ficam a até 3 pixels (~30 km) do
território passa a ser a borda dele naquele trecho. Entram todos os bolsões de terra livre entre o território e o traço; o que o
território tinha do outro lado sai e fica sem dono; o lado do território é o lado em que os bolsões fecham (sem bolsão, fica o pedaço
maior, e "Outro lado" troca). Uma ponta dentro do território a até 4 pixels (~40 km) da borda é completada até ela; mais para dentro, o
traço só corta onde cruza. Não vale quando "Não invadir" está desligado e o traço passa por outro dono: aí é o corte de vizinho de
antes (conquista). Um redesenho passado inteiro sobre um traço guardado aposenta o antigo (o desfazer devolve).

O traço guarda até 4.096 pontos.

**Grudar no rio** (`RiverSnap.cs`, caixa na barra do lápis, desligada por padrão): ao desenhar um traço novo, cada ponto com um rio a até
3–20 km (cresce com a altura da câmera) vai para o leito, e entre dois deles a linha anda pela rede de rios; uma entrada curta num
afluente é retirada. Os trechos são os de `rivers_indexed.rgbaf` (satélite e "Rios em destaque"); a cor natural desenha outra rede
(`build_rivers.py`) e pode divergir. Arrastar um ponto de um traço já aplicado não gruda.

Falta (próximas etapas): o clique, o balde e a área ainda são por pixel do mapa. O pincel redondo continua
preciso só até o pixel do mapa.

## Diplomacia e crônica (migração 32)

A ideia das relações entre países veio do Azgaar's Fantasy Map Generator; nenhum trecho do código dele foi usado.

- **Relação entre países** (`RegistryChronicle.cs`): um vínculo (`relation`) de um tipo diplomático. O código do tipo começa por `dip.` e
  ele tem uma linha em `diplomacy_type` (mão dupla ou única, e a cor vista de cada lado). Vêm sete: aliado, amigo, suspeita, rival, inimigo,
  desconhecido e vassalo/suserano; em Mundo → Tipos se cria, renomeia, troca a cor e apaga a que ninguém usa.
- **Sem registro = neutro.** Não se grava um vínculo para cada par do mundo.
- **Um par tem no máximo uma situação por instante**, seja qual for o sentido. `SetDiplomacy(a, b, tipo, t)` encerra em t a que valia e abre a
  nova (tipo `""` só encerra); `LinkDuring` recusa a sobreposição para quem gravar por outro caminho. Os vínculos comuns da ficha não listam as
  relações `dip.`, e dividir um país não copia as dele.
- **Mapa por relação** (modo Relações): `TerritoryEditor.set_relations_view(on, colors)` troca só a paleta da camada de países; o escolhido é o
  país selecionado e a data é a mostrada, então consultar o passado mostra as relações de lá. O shader muda o tom das cores
  (`map_tone`, em `globe.gdshader`); `diplomacy_legend.gd` repete a conta, para a legenda ter as cores que se veem.
- **Crônica** (`chronicle_event`, `chronicle_country`): título, tipo (texto livre), começo e fim (o último instante, incluído), texto, países e um
  ponto opcional. Quem escreve é o mestre: nada é calculado, e uma guerra é só um acontecimento com texto. Não é a agenda do `world_clock.gd`, que
  cuida de eventos futuros. Mudar uma relação oferece uma linha pronta, que só é gravada se ele quiser.
- Apagar um país tira o nome dele dos acontecimentos, mas os acontecimentos ficam. Tudo passa por `DomainHub.record` e desfaz com Ctrl+Z.

**Limites:** a lista mostra os 200 acontecimentos mais novos do filtro; as datas são só no calendário universal; não há distinção entre o que o
mestre e os jogadores veem.

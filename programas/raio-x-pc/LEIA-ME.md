# Raio-X da Máquina

Analisa um PC **antes de formatar** e **antes de passar o orçamento**.

A pergunta que ele responde é a que decide o serviço:

> **formatar vai resolver, ou tem peça com defeito?**

Errar essa resposta é o prejuízo clássico da assistência: formatar uma máquina
com disco morrendo. O cliente paga, leva pra casa, trava de novo em três dias e
conclui que o serviço foi mal feito. O programa existe para você nunca mais
descobrir isso depois de cobrar.

---

## Como usar na casa do cliente

1. Copie a pasta `raio-x-pc` inteira para um pendrive.
2. Na máquina do cliente, clique duas vezes em **`Iniciar.bat`**.
3. Clique em **Sim** quando o Windows pedir permissão.
4. Espere. Ao terminar, **o navegador abre sozinho** no relatório.

Com os nomes já impressos no papel:

```powershell
.\Raio-X.ps1 -Cliente "Maria Souza" -Tecnico "Marcos"
```

### Os quatro arquivos que saem

Tudo em `Relatorios\<NOME-DA-MAQUINA>-<data>\`:

| Arquivo | Para quem | O que tem |
|---|---|---|
| **`index.html`** | começa por aqui | A conclusão em uma frase, o resumo em números e o caminho para os outros três |
| `01-diagnostico.html` | o cliente | Estado da máquina, o que formatar resolve e o que não resolve, backup a fazer, orçamento em itens |
| `02-memoria.html` | a bancada | Código de cada tela azul, pentes, teste anterior, uso real da memória |
| `03-placa-mae.html` | quem decide upgrade | O que a placa aceita, o que dá para melhorar, em que ordem, com que peça, e se aceita Windows 11 |

Saem também o `laudo.txt` (tudo em texto puro, para quando não houver navegador)
e o `coleta.json` (os dados crus, para comparar a mesma máquina numa visita
futura).

**Por que separado:** cada página tem uma plateia. O cliente que só quer saber o
preço não deveria ter que rolar por tabela de slot PCI Express. E o técnico na
bancada não quer ler o texto que foi escrito para o cliente.

### Visual e impressão

As páginas são **autocontidas**: todo o CSS vai dentro do arquivo, nada é
buscado na internet. Abrem direto do pendrive, em máquina sem rede, e o cliente
pode abrir em casa depois.

- **Imprimir ou mandar por WhatsApp:** `Ctrl+P` na página → "Salvar como PDF".
  O desenho já está preparado para papel (sem as abas de navegação, sem sombra,
  sem quebrar cartão no meio da página).
- Funciona em tema claro e escuro, acompanhando o do sistema.
- Cor com significado fixo nas três páginas: **vermelho** é peça com defeito,
  **âmbar** é atenção, **cinza** é anotação, **verde** é está tudo bem.
- Sem JavaScript. Abre em qualquer navegador, inclusive em máquina antiga.

### Para ir mais rápido

A parte demorada é medir os dados do cliente (ele soma o tamanho de cada pasta).

```powershell
.\Raio-X.ps1 -SemBackup       # sem a varredura de dados (bem mais rápido)
.\Raio-X.ps1 -SemMemoria      # sem o diagnóstico de memória
.\Raio-X.ps1 -SemPlacaMae     # sem a página de placa-mãe e upgrades
.\Raio-X.ps1 -NaoAbrir        # não abre o navegador no fim
```

---

## O que ele NÃO faz (de propósito)

**Nada é alterado na máquina do cliente.** Só leitura: `Get-*`, consulta WMI,
leitura de registro e leitura de log de eventos. Não instala, não desinstala,
não limpa, não otimiza, não formata.

**Não copia o backup.** Ele diz *o que* precisa ser salvo e *quantos GB* são —
copiar é você, com a mídia na mão. Automatizar cópia de dado de cliente é jeito
rápido de sobrescrever a pasta errada; isso fica manual por decisão, não por
falta de tempo.

O único arquivo criado é o próprio laudo, em `Relatorios\`.

---

## As três caixas

Todo achado cai em uma delas. É isso que transforma diagnóstico em preço:

| Caixa | O que significa | Formatar resolve? | Vira o quê no orçamento |
|---|---|---|---|
| **HARDWARE** | Peça com defeito físico | **Não** — o problema volta | Peça + mão de obra |
| **SOFTWARE** | Vírus, lixo, sistema machucado | **Sim** | Só mão de obra |
| **LIMITE** | A peça funciona, mas é fraca | Em parte | Upgrade (oportunidade de venda) |

E cada achado carrega a **evidência** — o número que você mostra na tela para o
cliente. "Seu disco tem 37 setores realocados" convence; "acho que seu disco
está ruim" não.

---

## O que ele mede

**Hardware (o que formatar não resolve)**

- SMART cru do disco: setores realocados, pendentes e incorrigíveis — os três
  números que provam que um disco está morrendo
- Aviso de falha prevista pelo próprio disco
- Leituras e escritas que falharam de vez
- Erros de disco no log de eventos do Windows (30 dias) — evidência
  independente do SMART
- Erros de CRC, que apontam cabo/conector e não o disco
- Erros de hardware reportados pelo WHEA (memória, processador, barramento)
- Desgaste de SSD, temperatura do disco e da placa
- Desligamentos anormais repetidos (fonte, energia, superaquecimento)
- Dispositivos com falha — separando "sem driver" (software) de "a peça morreu"

**Software (o que formatar resolve)**

- Ameaças detectadas pelo Defender nos últimos 90 dias
- Antivírus ausente, desligado ou dois brigando entre si
- Programas indesejados conhecidos (barra de ferramentas, "otimizador", adware)
- Excesso de programas instalados e de itens na inicialização
- Tempo real de inicialização, medido pelo próprio Windows
- Volume marcado como "sujo" (chkdsk pendente)
- Windows fora de suporte, atualizações pendentes, ativação

**Memória (seção própria no laudo)**

Memória é o caso em que o mesmo sintoma — "deu tela azul" — pode ser peça ou
software. O que decide é o **código** de cada tela azul, e o programa lê isso do
log de eventos:

| Código | Aponta para | Orçamento |
|---|---|---|
| `0x1A` MEMORY_MANAGEMENT, `0x4E` PFN_LIST_CORRUPT, `0x12B`, `0x124` | **Memória** | Peça — formatar não resolve |
| `0xD1`, `0x133`, `0x9F`, `0x116` | **Driver** | Mão de obra — formatar resolve |
| `0x7A` KERNEL_DATA_INPAGE_ERROR, `0x7B` | **Disco** | Peça |

Além disso: resultado do teste de memória do Windows, se ele já rodou algum dia
(se rodou e achou erro, o diagnóstico está fechado); pentes misturados em marca,
modelo, tamanho ou velocidade; memória rodando abaixo do nominal; pressão de
memória no momento (se a máquina está usando o disco como memória, ela está
lenta por falta de RAM, não por sujeira); slots livres e máximo da placa, para
dimensionar o upgrade; e se existe arquivo de despejo guardado para analisar.

O programa também olha **quando** as telas azuis aconteceram. Um surto que
acabou há dois meses não é o mesmo problema que um surto que continua — e cobrar
troca de peça por algo que parou sozinho queima a confiança do cliente.

> **O Raio-X não dispara o teste de memória.** Ele exige reiniciar a máquina, e
> isso é decisão do cliente. Quando há suspeita, o laudo aponta para a
> ferramenta separada abaixo.
>
> Qualquer programa que prometa testar RAM em 10 segundos com o Windows ligado
> está mentindo.

---

## O teste de memória é uma ferramenta separada

`Teste-Memoria.bat` — **clique duplo só quando o cliente autorizar.**

Está separado do Raio-X de propósito: é a única parte que mexe na máquina do
cliente. O Raio-X nunca vai reiniciar nada por engano.

Abre num menu, em **modo somente leitura**. Nada é alterado sem você digitar uma
confirmação por extenso.

| Opção | O que faz | Altera a máquina? |
|---|---|---|
| Ver a situação | Pentes, telas azuis, teste anterior, BitLocker, se já há teste agendado | Não |
| Gerar o termo | Imprime a autorização para o cliente assinar, **já citando os códigos de tela azul daquela máquina** | Não (só grava o papel) |
| Abrir a janela do Windows | Abre o `mdsched`; quem clica é quem está na máquina | Não — o script não clica |
| Agendar p/ próximo boot | Marca o teste para a próxima vez que ligar. **Não reinicia agora** | Sim — `bcdedit` |
| Cancelar | Desfaz o agendamento | Sim — `bcdedit` |
| Ler o resultado | Lê o resultado do log e grava o anexo do laudo, já com o que significa para o orçamento | Não |

Por linha de comando, para conferir antes:

```powershell
.\Testar-Memoria.ps1                              # situação (padrão, só leitura)
.\Testar-Memoria.ps1 -AgendarProximoBoot -Simular # mostra o comando, não executa
.\Testar-Memoria.ps1 -Termo -Cliente "Maria Souza"
.\Testar-Memoria.ps1 -Resultado                   # depois que a máquina voltar
```

### ⚠️ BitLocker — a trava que mais importa aqui

Agendar o teste altera a configuração de inicialização. Em máquina com
**BitLocker ligado**, o Windows pode entender isso como alteração suspeita e
pedir a **chave de recuperação de 48 dígitos** no próximo boot. Sem a chave, o
cliente não entra mais na máquina e os dados ficam inacessíveis.

Por isso a ferramenta **bloqueia o agendamento** quando detecta BitLocker ativo,
e só segue com `-ConfirmoRiscoBitLocker` — que você só deve usar depois de o
cliente confirmar que tem a chave guardada. Os dois caminhos sem esse risco são
a janela do Windows e o MemTest86 por pendrive, que não mexem na inicialização.

O termo de autorização tem uma caixa específica para isso, para o cliente marcar.

### O que ele nunca faz

- **Não reinicia a máquina.** Em nenhum modo. Quem reinicia é você ou o cliente,
  na hora combinada.
- **Não usa `/default`** no `bcdedit`, só `/bootsequence` — que é marcação de uso
  único e se apaga sozinha depois do teste. Não há como deixar a máquina do
  cliente presa bootando no teste de memória.

Para pular ou ampliar a janela:

```powershell
.\Raio-X.ps1 -SemMemoria            # pula o diagnóstico de memória
.\Raio-X.ps1 -DiasMemoria 180       # olha 180 dias de tela azul, não 90
```

**Limite (o que só upgrade resolve)**

- Memória de 4 GB ou menos
- Windows instalado em HD mecânico em vez de SSD
- Falta de memória confirmada em uso (com o cálculo do upgrade: dá para
  acrescentar pente, ou tem que trocar os que existem?)

---

## Placa-mãe e upgrades — o relatório que vira venda

Responde a pergunta que mais aparece: **"dá para melhorar esse computador, ou
vale mais comprar outro?"**

Levanta o que a placa oferece e cruza com o que já está instalado:

- **Identificação:** fabricante, modelo, revisão, número de série, tipo de
  gabinete, BIOS (versão, data e idade), UEFI ou BIOS legado, Secure Boot
- **Processador:** socket, núcleos, e **quais processadores aquele socket aceita**
- **Memória:** tipo (DDR3/DDR4/DDR5 — comprar errado nem encaixa), instalado,
  slots ocupados e livres, máximo da placa, dual channel ou canal único
- **Slots de expansão:** quais existem e **quais estão livres** — é a informação
  mais prática, porque diz se cabe placa nova sem tirar nada
- **Armazenamento:** NVMe/M.2 e SATA presentes, quantos estão em uso
- **Vídeo, rede e USB:** inclusive detectar processador Intel com sufixo `F`,
  que **não tem vídeo integrado** — a máquina depende da placa de vídeo para dar
  imagem, e isso muda o diagnóstico de "não dá imagem"
- **Windows 11:** TPM, UEFI, Secure Boot, memória e disco conferidos um por um

### A ordem dos upgrades importa mais que a lista

Cada upgrade sai com **prioridade 1, 2 ou 3**, e com o motivo:

> Gastar em placa de vídeo numa máquina com 4 GB de RAM e disco mecânico é
> jogar dinheiro fora — e o cliente vai dizer que o upgrade não mudou nada.

Cada item traz **o que é hoje**, **para o que ir**, **qual peça**, o ganho
esperado em linguagem de cliente, e o **cuidado** (fonte, comprimento de M.2,
versão de BIOS, pente igual para dual channel).

### Limites honestos deste relatório

O Windows não sabe tudo sobre a placa. Ele **não** informa:

- quantas portas SATA existem no total (só as que têm disco ligado)
- se há um segundo slot M.2
- a velocidade máxima de memória que a placa aceita
- a potência da fonte

E a tabela de "qual processador o socket aceita" é **referência geral, não
promessa** — o suporte real depende do chipset e da versão da BIOS. O relatório
diz isso em todo lugar onde é relevante, e manda conferir no site do fabricante
**pelo modelo exato da placa** antes de comprar. Peça comprada pelo palpite
volta como prejuízo.

**Backup**

- Tamanho real de Desktop, Documentos, Downloads, Imagens, Vídeos, Músicas,
  Favoritos e OneDrive, por usuário
- Caixa de e-mail do Outlook (`.pst` / `.ost`) — o esquecimento mais caro
- Perfis de Chrome, Edge, Firefox e WhatsApp (favoritos, senhas, conversas)
- Pastas de dados fora da área do usuário (raiz do C:, outro disco)
- **Arquivos que estão só na nuvem** (OneDrive): aparecem na pasta mas o
  conteúdo não está na máquina. Copiar a pasta não copia esses arquivos — e eles
  somem na formatação se o login não voltar. Esse aviso sai em destaque.

---

## Estrutura

```
raio-x-pc\
  Iniciar.bat                  <- clique duplo na casa do cliente
  Raio-X.ps1                   <- o programa (nunca altera nada)
  Teste-Memoria.bat            <- SEPARADO: so com autorizacao do cliente
  Testar-Memoria.ps1           <- pode alterar a inicializacao (com travas)
  Recuperar-Dados.bat          <- SEPARADO: servico de recuperacao
  Recuperar-Dados.ps1          <- so leitura na origem, sempre
  Modulos\
    RaioX.Coleta.psm1          <- lê a máquina (só leitura)
    RaioX.Memoria.psm1         <- diagnóstico de memória e telas azuis
    RaioX.PlacaMae.psm1        <- o que a placa aceita + motor de upgrade
    RaioX.Regras.psm1          <- o cérebro: classifica e monta o orçamento
    RaioX.Backup.psm1          <- o que salvar antes de formatar
    RaioX.Relatorio.psm1       <- escreve o laudo em texto
    RaioX.Html.psm1            <- CSS e os blocos visuais
    RaioX.Paginas.psm1         <- monta as 4 páginas
    RaioX.Recuperacao.psm1     <- recuperação de dados (carving + lixeira)
  Relatorios\                  <- uma pasta por análise
```

> **Nota técnica:** todos os `.ps1` e `.psm1` são gravados em **UTF-8 com BOM**.
> Sem o BOM, o PowerShell 5.1 do Windows lê o arquivo como ANSI e embaralha
> todo acento. Se você editar algum deles em outro editor, confirme que ele
> salvou com BOM — senão o relatório sai com `Mem�ria`.

O motor de coleta nasceu do `Diagnostico-Maquina.ps1` que você já usava no
Tactical RMM, e foi ampliado com o que faltava para decidir uma formatação:
SMART cru, erros de disco no log, tempo medido de boot, WHEA e ativação.

---

## Recuperação de dados — serviço separado

`Recuperar-Dados.bat` — clique duplo. Serviço à parte, cobrado à parte.

### ⚠️ Leia isto antes de prometer qualquer coisa ao cliente

Apagar não limpa nada: só remove o nome do índice e marca o espaço como livre.
O arquivo continua lá **até alguém gravar em cima**. Daí vêm as três verdades
que decidem se o trabalho é aceitável:

| Situação | Chance | O que dizer |
|---|---|---|
| **SSD com TRIM ligado** | **Quase nula** | O SSD limpa sozinho os blocos livres, em minutos. **Nenhum programa do mundo recupera** — nem os pagos. Quem promete está mentindo ou não sabe. |
| SSD com TRIM desligado | Média | Vale tentar, sem garantia — o SSD também faz limpeza interna por conta própria |
| **Disco mecânico (HD)** | **Boa** | Não existe TRIM. É o cenário em que recuperação realmente funciona |

E as duas perguntas que o cliente sempre faz:

- **"Apaguei há 10 anos, dá?"** Em disco que continuou em uso, praticamente
  nunca — o espaço foi reescrito muitas vezes. A exceção real: disco que foi
  guardado na gaveta e não foi mais usado.
- **"Formatei, dá?"** Formatação **rápida** só apaga o índice: costuma dar
  certo. Formatação **completa** grava zero em todo o disco: não recupera nada.

> **A regra de ouro:** quanto menos a máquina for usada depois do acidente,
> maior a chance. Cada minuto ligada o Windows grava log, cache e atualização —
> e pode ser exatamente em cima do que o cliente quer de volta. **Oriente o
> cliente a desligar na hora.**

### A ordem de trabalho (é a ordem do menu)

**1. Avaliar** — 10 segundos, só leitura. Detecta SSD/HD, estado do TRIM,
espaço livre e dá o veredito **por disco**, com o que você pode ou não prometer.
Evita uma varredura de 6 horas que não vai achar nada.

**2. Lixeira** — tente **sempre** primeiro. É o único caminho que devolve o
arquivo com **nome e pasta originais**, porque o Windows guarda essa informação
num arquivo de controle ao lado (`$I`/`$R`). Taxa de sucesso alta, custo zero.

**3. Varredura (carving)** — o trabalho pesado. Varre o disco byte a byte
procurando assinatura de arquivo. Reconhece 19 tipos: JPEG, PNG, GIF, PDF,
Office novo e antigo, MP4/MOV, AVI/WAV, MP3, RAR, 7z, SQLite (WhatsApp e
navegador), PST do Outlook, TIFF e certificado PFX.

```powershell
.\Recuperar-Dados.ps1                                  # avaliar (padrão)
.\Recuperar-Dados.ps1 -Lixeira
.\Recuperar-Dados.ps1 -RestaurarLixeira -Destino E:\Recuperado
.\Recuperar-Dados.ps1 -Assinaturas                     # o que ele reconhece
.\Recuperar-Dados.ps1 -Termo -Cliente "Maria Souza"    # termo sem garantia
.\Recuperar-Dados.ps1 -Varrer -Origem \\.\D: -Destino E:\Rec -Tipos jpg,pdf
```

Limitar por tipo (`-Tipos jpg`) deixa a varredura **muito** mais rápida. Use
`-MaxArquivos 50` para testar antes de rodar o disco inteiro.

### As travas de segurança

- **A origem é aberta somente para leitura, sempre.** Nada é gravado no disco do
  cliente, em nenhum modo.
- **Recusa gravar no mesmo disco da origem.** É o erro que mais destrói dados em
  recuperação amadora: cada arquivo recuperado sobrescreveria outros ainda não
  recuperados, porque eles moram justamente no espaço livre. O programa compara
  o disco físico da origem e do destino e **bloqueia**.
- Varredura exige administrador e a palavra `VARRER` digitada.
- Restaurar a lixeira **copia**, não move — se algo der errado, os arquivos
  continuam lá.

### Limites honestos da varredura

- **Perde o nome e a pasta de origem.** Essa informação mora no índice do
  sistema de arquivos, que a formatação apaga primeiro. Os arquivos saem
  numerados e **o cliente vai ter que abrir para identificar** — em foto é
  rápido; em documento, não. Combine isso antes.
- **Arquivo fragmentado pode sair incompleto.** O carving assume que o arquivo
  está em pedaços contíguos no disco. Quando não está, sai um arquivo que não
  abre.
- **Alguns tipos não têm marca de fim** (`.doc` antigo, MP3, PST, SQLite). Nesses
  o programa grava até um limite, então o arquivo sai maior que o original —
  normalmente abre do mesmo jeito. A coluna "Acha o fim?" em `-Assinaturas` diz
  quais são.
- **Assinatura curta é veneno.** Isso apareceu no teste: `30 82` (2 bytes, do
  PFX) casa com lixo aleatório a cada 65 mil bytes — num disco de 500 GB seriam
  milhões de arquivos de porcaria. Por isso nenhuma assinatura tem menos de 4
  bytes, as frouxas exigem uma segunda marca de confirmação, e cabeçalho sem
  rodapé é **descartado** em vez de gravado truncado.
- **O que falta:** recuperação pela tabela do NTFS (o `$MFT`), que devolveria o
  **nome original** de arquivo apagado em disco não formatado — é o "scan
  normal" do Recuva. Não está implementado. Hoje o caminho com nome é a Lixeira;
  o carving é o caminho sem nome. Dá para construir, é o próximo passo natural.

---

## Limites honestos

- **Memória não é testada aqui, e não tem como ser** — ver a seção de memória
  acima. O programa reúne a prova que a máquina já produziu (código das telas
  azuis, teste anterior, pentes misturados) e diz se vale pedir o teste. Decidir
  pelo código da tela azul é muito melhor que chutar, mas não substitui o teste:
  um `0x1A` pode também vir de driver mal escrito ou de XMP instável.
- **SMART cru não existe em todo disco.** Em NVMe e em disco por USB o Windows
  costuma não entregar a tabela. Quando isso acontece o laudo diz
  `tabela SMART crua indisponível` em vez de inventar que está tudo bem.
- **Sem administrador o laudo fica incompleto** — saúde do disco e parte dos
  logs não são legíveis. O programa avisa no topo do laudo quando foi o caso.
- **Ele não vê problema de uso.** Se a máquina está sã e limpa e o cliente ainda
  reclama, a causa pode ser internet, um programa específico ou o jeito de usar.
  Nesse caso o laudo diz exatamente isso: investigue antes de vender formatação.

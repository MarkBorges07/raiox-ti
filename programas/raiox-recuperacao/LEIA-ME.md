# Raio-X Recuperação de Dados

Programa instalável para recuperar arquivos apagados de **HD, SSD, NVMe,
pendrive e cartão de memória**.

Feito para o jeito certo de trabalhar: o disco do cliente sai da máquina dele e
entra na sua, por **case USB ou cabo SATA**. Assim ele entra como disco
secundário, o Windows não grava nele, e você varre sem pressa.

## Instalar

Clique duas vezes em **`Instalar.bat`**.

Não baixa nada e não instala dependência — o compilador C# já vem dentro do
Windows. O resultado é um `.exe` nativo de verdade, com atalho no Menu Iniciar
e na Área de Trabalho.

O instalador **roda os testes do motor antes de instalar** e aborta se algum
falhar. Programa de recuperação com defeito destrói dados; melhor não instalar.

Para usar, o programa pede administrador — sem isso o Windows não deixa ler o
disco direto, e sem ler o disco direto não existe recuperação.

---

## A ordem de trabalho (são as abas, numeradas)

### Aba 1 — Disco

Lista tudo que está ligado, já dizendo **se vale tentar**. Esta é a parte mais
importante do programa:

| Situação | Chance | O que dizer ao cliente |
|---|---|---|
| **SSD com TRIM ligado** | **Quase nula** | O SSD limpa sozinho os blocos livres, em minutos. **Nenhum programa do mundo recupera** — nem os pagos |
| SSD com TRIM desligado | Média | Vale tentar, sem garantia |
| **HD mecânico** | **Boa** | Não existe TRIM. É onde recuperação funciona de verdade |
| **Pendrive / cartão** | **Boa** | A maioria não repassa TRIM ao chip. Cartão de câmera formatado por engano volta quase inteiro |

Rodar uma varredura de 6 horas num SSD com TRIM para não achar nada é perder o
dia e a confiança do cliente. Por isso a avaliação vem primeiro, e leva 10
segundos.

O disco onde o Windows está rodando aparece destacado e com aviso: varrer ele é
o pior cenário, porque o Windows grava nele sem parar enquanto você trabalha.

### Aba 2 — O que buscar

Marque pelo lado do cliente, não pelo lado técnico. Ele não pede "arquivos com
assinatura FF D8 FF E0"; ele pede "quero minhas fotos".

| Seção | Tipos | O que entra |
|---|---|---|
| **imagens** | 18 | JPEG, PNG, GIF, WebP, BMP, TIFF, HEIC do iPhone, e **RAW de câmera** (Canon CR2/CR3, Nikon NEF, Sony ARW, Panasonic RW2) |
| **documentos** | 6 | PDF, Word/Excel/PowerPoint novo e antigo, RTF, XML, HTML |
| **videos** | 10 | MP4, MOV, 3GP de celular, AVI, MKV/WebM, WMV, FLV, MPEG |
| **musicas** | 8 | MP3, WAV, FLAC, M4A/AAC, OGG/Opus, WMA, MIDI |
| **emails** | 4 | Caixa do Outlook (PST/OST), mensagem MSG, EML, Thunderbird |
| **bancos** | 3 | SQLite (**WhatsApp**, histórico e senhas de navegador), Access |
| **compactados** | 5 | RAR v4 e v5, 7-Zip, GZIP, CAB |
| **projetos** | 4 | Photoshop, AutoCAD, CorelDRAW, InDesign |
| **certificados** | 3 | PFX/P12, PEM, cofre do KeePass |

**61 tipos no total.** Buscar só o necessário deixa a varredura muito mais
rápida e o resultado mais limpo.

### Aba 3 — Varredura

Destino (tem que ser outro disco), opções e o botão de começar. Dá para
**pausar e parar** a qualquer momento, e retomar depois de onde ficou.

Mostra progresso real: GB lidos, porcentagem, MB/s, tempo decorrido e **quanto
falta**, mais os contadores de recuperados, danificados, repetidos e setores
defeituosos.

### Aba 4 — Resultados

Lista o que foi recuperado, com uma coluna **"Abre?"**. Clique duplo abre o
arquivo. O botão de relatório gera um documento para entregar ao cliente.

---

## O que este programa faz que os outros não fazem

### 1. Recupera o nome e a data de dentro do arquivo

Este é o diferencial. Quando o índice do disco morre, o nome e a pasta vão com
ele — por isso todo programa de recuperação entrega `000483.jpg` e empurra para
o cliente o trabalho de abrir 8 mil arquivos. Na prática, o cliente desiste.

Mas o arquivo carrega informação por dentro:

- **foto JPEG** → o EXIF tem a data e hora exatas em que a foto foi tirada,
  mais marca e modelo da câmera ou do celular
- **vídeo MP4** → a caixa `mvhd` tem a data de criação
- **Word, Excel, PowerPoint** → `docProps/core.xml` tem título, autor e data
- **PDF** → o dicionário `/Info` tem título, autor e data
- **SQLite** → os nomes de tabela revelam de quem é o banco (WhatsApp, Chrome,
  Firefox, senhas)

Resultado: em vez de `000483.jpg`, sai
**`2019-04-12_143055_Canon-EOS-1500D.jpg`**, dentro de `imagens/jpg/2019/04-abril/`.
E a data original é devolvida ao arquivo, então o cliente pode ordenar por data
no Explorer.

### 2. Valida cada arquivo de verdade

Depois de gravar, o arquivo é **aberto e conferido**: o JPEG tem início e fim? O
ZIP abre? O PDF tem tabela de referências? O SQLite tem o tamanho que declara?

O que está danificado vai para uma pasta separada. Isso é a diferença entre
entregar *"8 mil arquivos"* e entregar *"3.200 que ABREM, mais 800 danificados"*.
A maioria dos programas mistura tudo e deixa o cliente descobrir.

Bônus: o validador do ZIP descobre se é Word, Excel ou PowerPoint e **corrige a
extensão** — em vez de entregar tudo como `.zip`.

### 3. Aguenta disco morrendo

Disco com defeito dá erro de leitura, e a maioria dos programas aborta ou
congela. Aqui, ao errar um bloco, o motor volta e lê **setor por setor** dentro
dele, salvando os bons e anotando os ruins num arquivo.

É justamente o disco morrendo que mais aparece na bancada. E o relatório final
avisa o cliente que o disco tem problema físico e não deve voltar a ser usado.

### 4. Retoma de onde parou

Varredura de 4 TB leva muitas horas. O programa grava um ponto de parada a cada
20 segundos e continua depois — inclusive depois de desligar a máquina. Ele
confere se o ponto de parada é do mesmo disco antes de usar.

### 5. Não entrega a mesma foto 40 vezes

O mesmo arquivo aparece várias vezes no disco (cópia, cache, miniatura). O
conteúdo é somado (SHA-1) e o repetido é descartado.

### 6. Não deixa você destruir o próprio trabalho

**O programa se recusa a gravar no mesmo disco da origem.** É o erro que mais
destrói dados em recuperação amadora: cada arquivo recuperado sobrescreveria
outros ainda não recuperados, porque eles moram justamente no espaço livre.

E a origem é aberta **somente para leitura, sempre**. Nada é gravado no disco do
cliente, em nenhuma hipótese.

---

## A verdade sobre o que é possível

Apagar não limpa nada: só remove o nome do índice e marca o espaço como livre.
O arquivo continua lá **até alguém gravar em cima**.

**"Varre desde o dia que o HD foi comprado"** — disco não guarda linha do tempo.
Ele tem o conteúdo atual de cada setor, e nada mais. O que existe de mais
profundo é varrer **setor 0 até o último, sem pular nada**, incluindo espaço não
alocado e as sobras entre partições. É isso que este programa faz, e não existe
nível mais fundo: o que foi sobrescrito deixou de existir fisicamente. Nenhum
programa pago vai além — quem diz que vai, está vendendo.

**"Apaguei há 10 anos"** — em disco que continuou em uso, praticamente nunca: o
espaço foi reescrito muitas vezes. A exceção real é disco que foi guardado na
gaveta e não foi mais usado; aí os dados de 10 anos atrás podem estar intactos.

**"Formatei"** — formatação **rápida** só apaga o índice, e a recuperação
costuma dar certo. Formatação **completa** grava zero em todo o disco, e não
recupera nada.

> **A regra de ouro:** quanto menos o disco for usado depois do acidente, maior
> a chance. Cada minuto ligado, o Windows grava log, cache e atualização — e
> pode ser exatamente em cima do que o cliente quer de volta. **Mande o cliente
> desligar na hora.**

---

## Limites honestos

- **Perde a pasta de origem.** O nome dá para recuperar dos metadados; a
  estrutura de pastas, não — ela só existe no índice do sistema de arquivos.
- **Arquivo fragmentado pode sair incompleto.** O carving assume que o arquivo
  está em pedaços contíguos no disco. Quando não está, sai um arquivo que não
  abre — e o validador marca isso, em vez de esconder.
- **Alguns tipos não têm marca de fim** (`.doc` antigo, MP3, PST, SQLite, RAR).
  Nesses o programa grava até um limite, então o arquivo sai maior que o
  original. Normalmente abre do mesmo jeito.
- **O que falta:** leitura da tabela do NTFS (o `$MFT`). É o que devolveria o
  nome **e a pasta** originais de arquivo apagado em disco que **não** foi
  formatado — o "scan normal" do Recuva. Ainda não está implementado: hoje a
  recuperação é toda por assinatura. É o próximo passo natural do programa.

---

## Estrutura

```
raiox-recuperacao\
  Instalar.bat               <- clique duplo para instalar
  Instalar.ps1               <- compila, testa e instala
  LEIA-ME.md
  Fonte\
    Assinaturas.cs           <- catálogo de 61 tipos + validadores
    Metadados.cs             <- EXIF, MP4, Office, PDF, SQLite
    Dispositivos.cs          <- discos, pendrive, cartão + avaliação de chance
    Motor.cs                 <- varredura, setor defeituoso, retomada, dedup
    JanelaPrincipal.cs       <- a janela
    Programa.cs              <- entrada
    Teste.cs                 <- autoteste do motor
    EntradaTeste.cs
```

Para rodar os testes sem abrir a janela:

```
RaioXRecuperacao.exe /autoteste
```

> **Nota técnica:** os `.cs` são gravados em **UTF-8 com BOM**. Sem o BOM, o
> compilador do Windows lê como ANSI e todo acento do programa sai embaralhado
> na tela. O instalador corrige isso sozinho se você editar em outro editor.

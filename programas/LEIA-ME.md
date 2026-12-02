# Programas — índice e análise

Todos os programas criados por você ficam aqui, cada um na sua pasta. O núcleo de produtos
de cliente (`Modulos\`, `Produtos\`, `Comercial\`) continua na raiz do `raiox-ti`.

| Pasta | O que é | Tecnologia | Linhas de código |
|---|---|---|---|
| `raio-x-pc\` | Diagnóstico de PC que roda de pendrive, só leitura. Gera 3 relatórios HTML e um índice | PowerShell | ~7.600 |
| `raiox-recuperacao\` | Recuperação de arquivos apagados. Rode `Instalar.bat` para compilar o `.exe` | C# (csc do Windows) | ~3.800 |
| `seguranca\` | Verificação de senhas vazadas, gerador de senha demo com validade, plano de troca a partir do CSV do navegador | Python + .bat | ~970 |
| `forex-analise\` | Análise de EURUSD em 5 min, com interface, gráfico e backtest | Python (tkinter) | ~550 |

## Análise de semelhanças

**1. Família RaioX: `raio-x-pc` ↔ `raiox-ti` (a mais parecida, e a mais arriscada)**
- Mesmo padrão: PowerShell, relatório HTML autocontido, pontuação, prefixo `RaioX.*`.
- **Dois módulos têm o mesmo nome e código diferente:**
  - `RaioX.Relatorio.psm1`: 391 linhas no `raiox-ti` × 592 no `raio-x-pc` (879 linhas diferentes).
  - `RaioX.Backup.psm1`: 1.030 linhas no `raiox-ti` × 244 no `raio-x-pc` (1.274 linhas diferentes).
- **Risco:** se as duas pastas forem carregadas na mesma sessão, um módulo pode sobrescrever o outro.
- **Recomendação:** dar um prefixo diferente aos módulos do `raio-x-pc` (ex.: `RaioXPc.*`), ou
  unificar num motor compartilhado. A unificação mexe em código que hoje funciona, então só deve
  ser feita com os testes de cada programa rodando antes e depois.

**2. `raiox-recuperacao` ↔ `raio-x-pc` e `raiox-ti`: conceito parecido, código separado**
- Os três diagnosticam disco. Nenhum compartilha código: a recuperação é C#, os outros são PowerShell.
- Conceito em comum: o `RaioX.Backup` do `raiox-ti` faz "prova de restauração", que tem a mesma lógica de conferir byte a byte.

**3. `seguranca` e `forex-analise`: independentes**
- Python puro, sem código em comum com os outros. Ficam aqui por organização.

## Testes feitos nesta organização (01/12/2026)

| Programa | Verificação | Resultado |
|---|---|---|
| `raiox-recuperacao` | Compilou o núcleo e rodou o autoteste (`teste-nucleo.exe`) | **Todos os testes passaram** |
| `raio-x-pc` | Análise de sintaxe dos 41 scripts `.ps1/.psm1` do `raiox-ti` + `raio-x-pc` | 0 erros |
| `seguranca` | Compilação dos `.py` | OK |
| `forex-analise` | Compilação dos `.py` | OK |

**Não testado:** a execução do `raio-x-pc` (precisa de pendrive; o teste de memória exige reinício)
e os scripts do `raiox-ti` (dependem de rede). Só a sintaxe foi conferida.

## Removido do `forex-analise`
`__pycache__` e `_build` (saídas geradas pelo Python e pelo PyInstaller, recriáveis). O `.exe` foi mantido.

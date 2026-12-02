# Raio-X de TI

> **Começando agora ou voltando depois de um tempo?** Execute `Iniciar.ps1` —
> ele abre o `MANUAL.html`, que explica o sistema inteiro e a rotina diária, e o
> painel de prospects. Este README é a referência técnica; o manual é o operacional.

Suíte de auditorias de TI para pequenas e médias empresas. Cada produto roda em
PowerShell 5.1 sem instalar nada, é **somente leitura**, e gera um relatório HTML
autocontido — pronto para *Imprimir → Salvar como PDF* e entregar ao cliente.

```
raiox-ti/
├── Modulos/
│   ├── RaioX.Relatorio.psm1   motor de relatório (HTML, pontuação, console)
│   └── RaioX.Dns.psm1         consultas DNS e teste de porta TCP
├── Produtos/
│   ├── Invoke-EmailDiagnostico.ps1
│   └── Invoke-TriagemLote.ps1  triagem comercial em lote (ranking de prospect)
├── Comercial/                 contrato, termo, oferta e mensagens de abordagem
└── Relatorios/                saída (criada na primeira execução)
```

## Produtos

| Produto | Status | Ticket sugerido |
|---|---|---|
| **E-mail** — MX, SPF, DKIM, DMARC, DNSBL, portas | pronto | R$ 300–800 avulso · R$ 150–400/mês |
| **Vencimentos** — SSL, domínio, certificado A1/A3 | a fazer | R$ 150–250/mês |
| **Backup** — job rodou, cresceu, cópia externa, teste de restauração | a fazer | R$ 500 · R$ 300–600/mês |
| **Active Directory** — contas órfãs, senha eterna, excesso de admin | a fazer | R$ 800–2.000 |
| **LGPD** — varredura de CPF/dados sensíveis em compartilhamentos | a fazer | R$ 1.500–4.000 |
| **Exposição externa** — RDP aberto, portas administrativas, SMBv1 | a fazer | R$ 600–1.500 |

## Uso

```powershell
.\Produtos\Invoke-EmailDiagnostico.ps1 -Dominio cliente.com.br -Empresa "Nome" -AbrirRelatorio
```

Em lote — a base do plano de monitoramento mensal:

```powershell
'clienteA.com.br','clienteB.com.br' | ForEach-Object {
    .\Produtos\Invoke-EmailDiagnostico.ps1 -Dominio $_
} | Select-Object Dominio, Pontuacao, Criticos, Alertas | Format-Table
```

### Triagem comercial

Roda o diagnóstico numa lista e ordena por **temperatura comercial** — quão
fácil é vender o conserto, que não é o mesmo que a nota técnica. Devolve, para
cada domínio, o **gancho**: a frase de abertura em linguagem de dono, baseada no
achado real.

```powershell
.\Produtos\Invoke-TriagemLote.ps1 -Arquivo .\Comercial\prospects.txt
```

DKIM não entra na temperatura, de propósito: a varredura de seletores não prova
ausência (regra 3), então não pode virar argumento de venda.

A oferta e as mensagens prontas estão em `Comercial/Oferta-Blindagem-Email.md` e
`Comercial/Abordagem.md`.

## Como adicionar um produto novo

Todo produto faz três coisas e nada além disso:

```powershell
Import-Module (Join-Path $raizSuite 'Modulos\RaioX.Relatorio.psm1') -Force

# 1. coletar e transformar em verificações
$v = @()
$v += New-Verificacao -Id 'algo' -Titulo 'Nome legível' -Status 'ALERTA' `
        -Peso 25 -Nota 0.4 `
        -Resumo 'Uma frase que o dono da empresa entende.' `
        -Detalhes @('Por que isso importa em linguagem de negócio.') `
        -Recomendacao 'O que fazer, no imperativo.' `
        -Bruto @('evidência técnica crua')

# 2. pontuar
$p = Get-PontuacaoPonderada -Verificacoes $v

# 3. gerar e salvar
$html = New-RelatorioHtml -Titulo 'Nome do produto' -Alvo $alvo -Verificacoes $v -Pontuacao $p
Save-RelatorioHtml -Html $html -PastaPadrao (Join-Path $raizSuite 'Relatorios') -Alvo $alvo
```

Contrato dos campos:

- **Status** — `OK`, `ALERTA`, `CRITICO` ou `INFO`. `INFO` não entra na nota.
- **Peso** — importância relativa. `0` para itens meramente informativos.
- **Nota** — de 0 a 1, quanto do peso foi conquistado.
- **Resumo** — para o dono da empresa. Sem sigla, sem jargão.
- **Detalhes** — por que importa, em consequência de negócio.
- **Recomendação** — vira item do plano de ação. Só preencha se houver ação.
- **Bruto** — evidência técnica, exibida em bloco recolhível e oculta na impressão.

Padronize o retorno do script com `Produto`, `Pontuacao`, `Criticos`, `Alertas`
e `Relatorio`, para que o consolidado mensal funcione com qualquer produto.

## Regras da suíte

1. **Somente leitura.** Nenhum produto altera configuração. Correção é serviço
   separado, feito à mão e com aprovação.
2. **Escapar tudo.** Dado vindo de terceiro passa por `ConvertTo-HtmlSeguro`.
3. **Nunca inventar diagnóstico.** Quando a verificação não é conclusiva, o
   status é `ALERTA` com a limitação escrita — como no DKIM, cuja varredura de
   seletor não prova ausência.
4. **Autorização por escrito** antes de rodar LGPD e Exposição externa em rede
   de cliente. Sem exceção.

## Comercial

Escada de valor: **diagnóstico** (isca, grátis ou R$ 300 abatido) → **implantação**
(R$ 800–2.500) → **plano mensal** (R$ 400–1.500), que é o objetivo real.

Na proposta ofereça três planos; a maioria escolhe o do meio, e o do meio é o que
você quer vender.

Melhor canal de prospecção: **escritório de contabilidade** (atende 150–300
empresas, conhece o dono de cada uma) com 20% de comissão por indicação. Depois,
fornecedores e parceiros que já te conhecem.

Tática que converte: rodar o diagnóstico de e-mail **antes** do contato — ele usa
só DNS público, não precisa de acesso nem autorização — e chegar com o PDF pronto.

Ao falar com o dono, diga *"seu e-mail está caindo em spam e você está perdendo
pedido"*, nunca *"seu SPF está com 12 lookups"*.

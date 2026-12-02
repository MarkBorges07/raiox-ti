# Verificação de senhas vazadas

## Uso

Dê duplo clique em **VERIFICAR SENHAS.bat**.

Ele procura sozinho o CSV de senhas exportado do navegador (Downloads,
Área de Trabalho e esta pasta), mostra o que achou e pergunta qual usar.
Se não achar nenhum, ensina como exportar e oferece o modo manual.

No fim, oferece apagar o CSV com sobrescrita — aceite.

## Exportar as senhas do navegador

- **Chrome:** `chrome://password-manager/settings` → Baixar arquivo
- **Edge:** `edge://wallet/passwords/settings` → Exportar senhas

O Windows pede a senha do computador. É normal.

## Por que é seguro

A senha nunca sai da máquina. O script calcula o SHA-1 localmente e envia
apenas os **5 primeiros caracteres** do hash. O servidor devolve todos os
hashes com esse prefixo (500 a 3000) e a comparação acontece aqui. O
servidor não tem como saber qual era a sua. Chama-se k-anonymity.

Nada é gravado. Nada vai para outro lugar.

## O que ele não faz

Verifica **senhas**, não e-mails. Para ver em quais vazamentos o seu e-mail
apareceu, use **haveibeenpwned.com** direto no navegador — pela API isso
exige chave paga, pelo site é grátis.

Não use outros sites de "verificar vazamento": a maioria existe para
coletar e-mails válidos.

## Modos alternativos

    python verificar-senhas.py             procura o CSV sozinho
    python verificar-senhas.py arquivo.csv usa esse arquivo
    python verificar-senhas.py --digitar   digita as senhas na mão

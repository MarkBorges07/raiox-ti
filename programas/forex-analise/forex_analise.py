# -*- coding: utf-8 -*-
"""
Análise de mercado Forex — velas 5min + sentimento + gráfico + backtest.

Fonte de dados: Twelve Data (limpa) se houver chave; senão Yahoo (fallback).
  -> Chave grátis em https://twelvedata.com  ->  ponha em td_key.txt (nesta pasta)
     ou na variável de ambiente TWELVEDATA_KEY.

Uso:
    python forex_analise.py EURUSD                 # relatório
    python forex_analise.py USDCAD --chart         # + gráfico PNG
    python forex_analise.py GBPUSD --backtest      # + backtest com payout
    python forex_analise.py EURUSD --loop          # atualiza a cada 5min
    python forex_analise.py EURUSD --csv --chart --backtest
    Opções extras: --payout 0.87   --rsi-low 30 --rsi-high 70

NÃO é conselho financeiro nem promessa de lucro. Ferramenta de ESTUDO.
Payout < 100% torna opções binárias de expectativa NEGATIVA por design.
"""
import os, sys, time, argparse, warnings
warnings.filterwarnings("ignore")
import pandas as pd

HERE = os.path.dirname(os.path.abspath(__file__))
HORAS = 72
VELAS_72H = int(HORAS * 60 / 5)

PARES = {
    "EURUSD": ["EUR", "USD"], "USDCAD": ["USD", "CAD"], "GBPUSD": ["GBP", "USD"],
    "USDJPY": ["USD", "JPY"], "AUDUSD": ["AUD", "USD"], "USDCHF": ["USD", "CHF"],
    "NZDUSD": ["NZD", "USD"], "EURJPY": ["EUR", "JPY"], "EURGBP": ["EUR", "GBP"],
}
RSS_FEEDS = [
    "https://www.forexlive.com/feed/news",
    "https://www.fxstreet.com/rss/news",
    "https://www.investing.com/rss/news_1.rss",
    "https://www.dailyfx.com/feeds/market-news",
]

# ---------------------------------------------------------------- chave TD
def td_key():
    k = os.environ.get("TWELVEDATA_KEY")
    if k: return k.strip()
    f = os.path.join(HERE, "td_key.txt")
    if os.path.exists(f):
        return open(f, encoding="utf-8").read().strip()
    return None

# ---------------------------------------------------------------- dados
def _flatten(df):
    if isinstance(df.columns, pd.MultiIndex):
        df.columns = df.columns.get_level_values(0)
    return df

def baixar_twelvedata(par, barras, key):
    import requests
    a, b = PARES[par]
    url = "https://api.twelvedata.com/time_series"
    p = {"symbol": f"{a}/{b}", "interval": "5min",
         "outputsize": min(max(barras, 100), 5000), "apikey": key, "format": "JSON"}
    r = requests.get(url, params=p, timeout=30).json()
    if "values" not in r:
        raise RuntimeError(r.get("message", "resposta inválida da Twelve Data"))
    df = pd.DataFrame(r["values"])
    df["datetime"] = pd.to_datetime(df["datetime"])
    df = df.set_index("datetime").sort_index()
    df = df.rename(columns=str.capitalize)[["Open", "High", "Low", "Close"]].astype(float)
    return df

def baixar_yahoo(par, barras):
    import yfinance as yf
    dias = max(5, int(barras / (12 * 24 * 5 / 7)) + 3)
    period = f"{min(dias,59)}d"
    df = yf.download(f"{par}=X", period=period, interval="5m", progress=False, auto_adjust=True)
    df = _flatten(df)[["Open", "High", "Low", "Close"]].dropna()
    return df

def baixar(par, barras=None, horas=None, forcar=None):
    need = barras or (int(horas * 12) + 60 if horas else VELAS_72H)
    key = td_key(); fonte = "Yahoo"
    df = None
    if forcar != "yahoo" and key:
        try:
            df = baixar_twelvedata(par, need, key); fonte = "Twelve Data"
        except Exception as e:
            print(f"  (Twelve Data falhou: {e} — usando Yahoo)")
    if df is None:
        df = baixar_yahoo(par, need)
    if horas:                                    # recorta pelas últimas N horas de mercado
        df = df[df.index >= df.index.max() - pd.Timedelta(hours=horas)]
    elif barras:
        df = df.tail(barras)
    return df, fonte

# ---------------------------------------------------------------- indicadores
def ema(s, n): return s.ewm(span=n, adjust=False).mean()
def rsi(s, n=14):
    d = s.diff(); g = d.clip(lower=0).rolling(n).mean(); p = (-d.clip(upper=0)).rolling(n).mean()
    return 100 - 100 / (1 + g / p.replace(0, 1e-9))
def macd(s, r=12, l=26, sig=9):
    linha = ema(s, r) - ema(s, l); s2 = ema(linha, sig); return linha, s2, linha - s2
def atr(df, n=14):
    hl = df["High"] - df["Low"]; hc = (df["High"] - df["Close"].shift()).abs(); lc = (df["Low"] - df["Close"].shift()).abs()
    return pd.concat([hl, hc, lc], axis=1).max(axis=1).rolling(n).mean()
def bollinger(s, n=20, k=2):
    m = s.rolling(n).mean(); d = s.rolling(n).std(); return m, m + k * d, m - k * d
def pip(par): return 0.01 if "JPY" in par else 0.0001

# ---------------------------------------------------------------- estatística
def estatistica(df, par):
    p = pip(par); corpo = df["Close"] - df["Open"]; fech = df["Close"]
    ml, msig, mh = macd(fech); mid, up, lo = bollinger(fech)
    e9, e21, e50 = ema(fech, 9).iloc[-1], ema(fech, 21).iloc[-1], ema(fech, 50).iloc[-1]
    tend = ("ALTA (EMAs pra cima)" if e9 > e21 > e50 else
            "BAIXA (EMAs pra baixo)" if e9 < e21 < e50 else "LATERAL / indefinida")
    ph = df.assign(d=(corpo > 0)).groupby(df.index.hour)["d"].mean() * 100
    return dict(velas=len(df), ini=df.index.min(), fim=df.index.max(),
                alta=int((corpo > 0).sum()), baixa=int((corpo < 0).sum()), doji=int((corpo == 0).sum()),
                pct_alta=100 * (corpo > 0).mean(), range_medio=((df.High - df.Low) / p).mean(),
                range_max=((df.High - df.Low) / p).max(), corpo_medio=(corpo.abs() / p).mean(),
                preco=fech.iloc[-1], e9=e9, e21=e21, e50=e50, rsi=rsi(fech).iloc[-1],
                macd_hist=mh.iloc[-1], atr_pips=atr(df).iloc[-1] / p, tend=tend, porhora=ph,
                var72=(fech.iloc[-1] - fech.iloc[0]) / p)

# ---------------------------------------------------------------- notícias
def sentimento(moedas):
    try:
        import feedparser
        from vaderSentiment.vaderSentiment import SentimentIntensityAnalyzer
    except Exception as e:
        return None, f"(sentimento indisponível: {e})"
    sia = SentimentIntensityAnalyzer(); manch = []
    for u in RSS_FEEDS:
        try:
            for e in feedparser.parse(u).entries[:25]:
                manch.append(f"{e.get('title','')} {e.get('summary','')}")
        except Exception:
            pass
    if not manch: return None, "(nenhuma manchete obtida)"
    sc = {m: [] for m in moedas}; ger = []
    for t in manch:
        c = sia.polarity_scores(t)["compound"]; ger.append(c); U = t.upper()
        for m in moedas:
            if m in U: sc[m].append(c)
    return dict(n=len(manch), geral=sum(ger) / len(ger),
                por={m: (sum(v) / len(v) if v else None, len(v)) for m, v in sc.items()}), None

def rot(x): return "sem dados" if x is None else (f"POSITIVO (+{x:.2f})" if x >= .15 else f"NEGATIVO ({x:.2f})" if x <= -.15 else f"NEUTRO ({x:+.2f})")

# ---------------------------------------------------------------- gráfico
def grafico(df, par):
    import mplfinance as mpf
    d = df.tail(200).copy()
    fech = d["Close"]
    mid, up, lo = bollinger(fech)
    ap = [
        mpf.make_addplot(ema(fech, 9), color="#2E86DE", width=1),
        mpf.make_addplot(ema(fech, 21), color="#E67E22", width=1),
        mpf.make_addplot(ema(fech, 50), color="#8E44AD", width=1),
        mpf.make_addplot(up, color="#95a5a6", width=.7, linestyle="--"),
        mpf.make_addplot(lo, color="#95a5a6", width=.7, linestyle="--"),
        mpf.make_addplot(rsi(fech), panel=1, color="#16a085", width=1, ylabel="RSI"),
    ]
    out = os.path.join(HERE, f"grafico_{par}.png")
    mpf.plot(d, type="candle", style="charles", addplot=ap, panel_ratios=(3, 1),
             figscale=1.4, title=f"{par}  (5min, EMAs 9/21/50 + Bollinger + RSI)",
             savefig=dict(fname=out, dpi=130, bbox_inches="tight"))
    return out

# ---------------------------------------------------------------- backtest
def backtest(df, par, payout=0.87, rsi_low=30, rsi_high=70):
    fech = df["Close"]; r = rsi(fech); mid, up, lo = bollinger(fech)
    trades = wins = 0; unidades = 0.0; longs = shorts = 0
    for i in range(50, len(df) - 1):
        pred = None
        if r.iloc[i] < rsi_low and fech.iloc[i] < lo.iloc[i]:   pred = "UP"
        elif r.iloc[i] > rsi_high and fech.iloc[i] > up.iloc[i]: pred = "DOWN"
        if pred is None: continue
        subiu = fech.iloc[i + 1] > fech.iloc[i]
        acerto = (pred == "UP" and subiu) or (pred == "DOWN" and not subiu and fech.iloc[i + 1] != fech.iloc[i])
        trades += 1; longs += pred == "UP"; shorts += pred == "DOWN"
        if acerto: wins += 1; unidades += payout
        else: unidades -= 1
    be = 1 / (1 + payout) * 100
    return dict(trades=trades, wins=wins, winrate=(100 * wins / trades if trades else 0),
                unidades=unidades, breakeven=be, longs=longs, shorts=shorts, payout=payout,
                barras=len(df))

# ---------------------------------------------------------------- relatório
def relatorio(par, args):
    print("=" * 62)
    print(f"  ANÁLISE FOREX — {par}   (velas 5min, últimas {HORAS}h)")
    print("=" * 62)
    df, fonte = baixar(par, horas=HORAS)
    if df is None or len(df) < 60:
        print("!! dados insuficientes."); return
    s = estatistica(df, par)
    print(f"Fonte: {fonte}   Período: {s['ini']} -> {s['fim']} (UTC)")
    print(f"Velas: {s['velas']}   Preço: {s['preco']:.5f}   Var 72h: {s['var72']:+.1f} pips\n")
    print("- DIREÇÃO -")
    print(f"  Alta {s['alta']} ({s['pct_alta']:.1f}%) | Baixa {s['baixa']} | Doji {s['doji']}")
    print(f"  Range médio {s['range_medio']:.1f} pips (máx {s['range_max']:.1f}) | Corpo {s['corpo_medio']:.1f} pips\n")
    print("- INDICADORES -")
    print(f"  Tendência: {s['tend']}")
    print(f"  EMA 9/21/50: {s['e9']:.5f}/{s['e21']:.5f}/{s['e50']:.5f}")
    rlab = "(sobrecompra)" if s['rsi'] >= 70 else "(sobrevenda)" if s['rsi'] <= 30 else ""
    print(f"  RSI {s['rsi']:.1f} {rlab} | MACD {s['macd_hist']:+.6f} | ATR {s['atr_pips']:.1f} pips\n")
    print("- % ALTA POR HORA (UTC) -")
    m = s["porhora"].sort_values(ascending=False)
    print("  Compradoras:", ", ".join(f"{h:02d}h={v:.0f}%" for h, v in m.head(3).items()))
    print("  Vendedoras :", ", ".join(f"{h:02d}h={v:.0f}%" for h, v in m.tail(3).items()), "\n")
    print("- SENTIMENTO DE NOTÍCIAS -")
    sent, err = sentimento(PARES[par])
    if err: print(" ", err)
    else:
        print(f"  {sent['n']} manchetes | tom geral: {rot(sent['geral'])}")
        for mo, (sc, n) in sent["por"].items():
            print(f"  {mo}: {rot(sc)}  ({n} citam {mo})")
    print()
    if args.csv:
        out = os.path.join(HERE, f"velas_{par}_72h.csv"); df.to_csv(out); print(f"[CSV] {out}")
    if args.chart:
        try: print(f"[Gráfico] {grafico(df, par)}")
        except Exception as e: print(f"  (gráfico falhou: {e})")
    if args.backtest:
        dfb, fb = baixar(par, barras=3000)  # histórico maior p/ backtest
        b = backtest(dfb, par, args.payout, args.rsi_low, args.rsi_high)
        print("\n- BACKTEST (RSI + Bollinger, entrada na próxima vela) -")
        print(f"  Fonte {fb} | {b['barras']} velas analisadas | payout {b['payout']*100:.0f}%")
        print(f"  Trades: {b['trades']}  (UP {b['longs']} / DOWN {b['shorts']})")
        print(f"  Acertos: {b['wins']}  ->  taxa de acerto: {b['winrate']:.1f}%")
        print(f"  Resultado: {b['unidades']:+.2f} unidades  (1 unid = 1 aposta)")
        print(f"  >> Acerto de equilíbrio (break-even): {b['breakeven']:.1f}%")
        veredito = "LUCRO no período" if b['unidades'] > 0 else "PREJUÍZO no período"
        print(f"  >> Veredito: {veredito}. {'Acima' if b['winrate']>b['breakeven'] else 'Abaixo'} do break-even.")
    print("=" * 62)

def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("par", nargs="?", default="EURUSD")
    ap.add_argument("--csv", action="store_true")
    ap.add_argument("--chart", action="store_true")
    ap.add_argument("--backtest", action="store_true")
    ap.add_argument("--loop", action="store_true")
    ap.add_argument("--payout", type=float, default=0.87)
    ap.add_argument("--rsi-low", dest="rsi_low", type=int, default=30)
    ap.add_argument("--rsi-high", dest="rsi_high", type=int, default=70)
    a = ap.parse_args()
    par = a.par.upper().replace("/", "").replace("\\", "")
    if par not in PARES:
        print("Pares:", ", ".join(PARES), "\nUsando EURUSD."); par = "EURUSD"
    if a.loop:
        print("Modo loop (Ctrl+C para sair). Atualiza a cada 5min.")
        try:
            while True:
                relatorio(par, a); print("\n... próxima atualização em 5min ...\n"); time.sleep(300)
        except KeyboardInterrupt:
            print("\nEncerrado.")
    else:
        relatorio(par, a)

if __name__ == "__main__":
    main()

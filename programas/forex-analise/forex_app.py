# -*- coding: utf-8 -*-
"""
Forex Analyzer — Aplicativo Windows (GUI) de análise de mercado 5min.
Reaproveita o motor de forex_analise.py: dados, indicadores, sentimento,
gráfico e backtest.

Rodar:   python forex_app.py
Teste:   python forex_app.py --selftest   (abre e fecha sozinho p/ validar)

NÃO é conselho financeiro. Ferramenta de estudo. Binárias têm EV negativo.
"""
import os, sys, threading, traceback
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import tkinter as tk
from tkinter import ttk, messagebox

import matplotlib
matplotlib.use("TkAgg")
from matplotlib.backends.backend_tkagg import FigureCanvasTkAgg

import forex_analise as fx

BG = "#0f1720"; CARD = "#17222e"; FG = "#e6edf3"; MUT = "#8ba0b3"
ACC = "#2ea36b"; ACC2 = "#2E86DE"; WARN = "#e0a458"; RED = "#e05a5a"
FONT = ("Segoe UI", 10); MONO = ("Consolas", 10); TITLE = ("Segoe UI Semibold", 15)


class ForexApp:
    def __init__(self, root):
        self.root = root
        root.title("Forex Analyzer — Análise 5min (estudo)")
        root.geometry("1120x720")
        root.configure(bg=BG)
        root.minsize(960, 620)
        self._auto = False
        self._auto_job = None
        self._build_style()
        self._build_ui()

    # ---------------------------------------------------------------- estilo
    def _build_style(self):
        st = ttk.Style()
        try: st.theme_use("clam")
        except Exception: pass
        st.configure(".", background=BG, foreground=FG, font=FONT)
        st.configure("TFrame", background=BG)
        st.configure("Card.TFrame", background=CARD)
        st.configure("TLabel", background=BG, foreground=FG)
        st.configure("Card.TLabel", background=CARD, foreground=FG)
        st.configure("Mut.TLabel", background=BG, foreground=MUT)
        st.configure("TButton", font=("Segoe UI Semibold", 10), padding=7)
        st.map("TButton", background=[("active", "#25415c")])
        st.configure("Accent.TButton", background=ACC, foreground="white")
        st.map("Accent.TButton", background=[("active", "#25835a")])
        st.configure("TCombobox", fieldbackground=CARD, background=CARD, foreground=FG)
        st.configure("TNotebook", background=BG, borderwidth=0)
        st.configure("TNotebook.Tab", background=CARD, foreground=MUT, padding=(16, 7))
        st.map("TNotebook.Tab", background=[("selected", "#20303f")], foreground=[("selected", FG)])

    # ---------------------------------------------------------------- layout
    def _build_ui(self):
        top = ttk.Frame(self.root, padding=(14, 12)); top.pack(fill="x")
        ttk.Label(top, text="Forex Analyzer", font=TITLE).pack(side="left")
        ttk.Label(top, text="  velas de 5 min · últimas 72h · sentimento · backtest",
                  style="Mut.TLabel").pack(side="left", pady=(6, 0))

        # controles
        ctl = ttk.Frame(self.root, style="Card.TFrame", padding=12)
        ctl.pack(fill="x", padx=14)
        ttk.Label(ctl, text="Par:", style="Card.TLabel").grid(row=0, column=0, padx=(0, 6))
        self.par = tk.StringVar(value="EURUSD")
        cb = ttk.Combobox(ctl, textvariable=self.par, values=list(fx.PARES),
                          width=10, state="readonly"); cb.grid(row=0, column=1)
        ttk.Label(ctl, text="Payout:", style="Card.TLabel").grid(row=0, column=2, padx=(16, 6))
        self.payout = tk.StringVar(value="0.87")
        ttk.Entry(ctl, textvariable=self.payout, width=6).grid(row=0, column=3)
        ttk.Label(ctl, text="RSI baixo/alto:", style="Card.TLabel").grid(row=0, column=4, padx=(16, 6))
        self.rlow = tk.StringVar(value="30"); self.rhigh = tk.StringVar(value="70")
        ttk.Entry(ctl, textvariable=self.rlow, width=4).grid(row=0, column=5)
        ttk.Entry(ctl, textvariable=self.rhigh, width=4).grid(row=0, column=6, padx=(4, 0))

        ttk.Label(ctl, text="Chave Twelve Data:", style="Card.TLabel").grid(row=1, column=0, columnspan=2, pady=(10, 0), sticky="w")
        self.tdkey = tk.StringVar(value=fx.td_key() or "")
        ttk.Entry(ctl, textvariable=self.tdkey, width=34, show="•").grid(row=1, column=2, columnspan=3, pady=(10, 0), sticky="w")
        ttk.Button(ctl, text="Salvar chave", command=self.salvar_chave).grid(row=1, column=5, columnspan=2, pady=(10, 0))

        # botões de ação
        act = ttk.Frame(self.root, padding=(14, 10)); act.pack(fill="x")
        self.btn_all = ttk.Button(act, text="▶  Analisar Tudo", style="Accent.TButton", command=self.analisar_tudo)
        self.btn_all.pack(side="left")
        ttk.Button(act, text="Só Relatório", command=lambda: self.rodar(chart=False, bt=False)).pack(side="left", padx=6)
        ttk.Button(act, text="Gráfico", command=lambda: self.rodar(chart=True, bt=False)).pack(side="left", padx=6)
        ttk.Button(act, text="Backtest", command=lambda: self.rodar(chart=False, bt=True)).pack(side="left", padx=6)
        self.btn_auto = ttk.Button(act, text="⟳ Auto: OFF", command=self.toggle_auto); self.btn_auto.pack(side="left", padx=6)
        self.status = ttk.Label(act, text="Pronto.", style="Mut.TLabel"); self.status.pack(side="right")

        # abas: relatório + gráfico
        nb = ttk.Notebook(self.root); nb.pack(fill="both", expand=True, padx=14, pady=(0, 6))
        self.tab_rel = ttk.Frame(nb); self.tab_graf = ttk.Frame(nb)
        nb.add(self.tab_rel, text="  Relatório  "); nb.add(self.tab_graf, text="  Gráfico  ")
        self.nb = nb
        self.txt = tk.Text(self.tab_rel, bg="#0b1017", fg=FG, insertbackground=FG,
                           font=MONO, relief="flat", padx=14, pady=12, wrap="word")
        self.txt.pack(fill="both", expand=True)
        self.txt.tag_configure("h", foreground=ACC2, font=("Consolas", 11, "bold"))
        self.txt.tag_configure("g", foreground=ACC); self.txt.tag_configure("r", foreground=RED)
        self.txt.tag_configure("w", foreground=WARN)
        self.graf_holder = ttk.Frame(self.tab_graf); self.graf_holder.pack(fill="both", expand=True)
        self._canvas = None

        ttk.Label(self.root, text="⚠ Ferramenta de estudo — não é conselho financeiro. "
                  "Opções binárias têm expectativa negativa (payout < 100%). Gerencie risco.",
                  style="Mut.TLabel").pack(fill="x", padx=14, pady=(0, 8))

    # ---------------------------------------------------------------- ações
    def salvar_chave(self):
        k = self.tdkey.get().strip()
        p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "td_key.txt")
        try:
            if k:
                open(p, "w", encoding="utf-8").write(k)
                messagebox.showinfo("Twelve Data", "Chave salva. Próxima análise usará a Twelve Data.")
            elif os.path.exists(p):
                os.remove(p); messagebox.showinfo("Twelve Data", "Chave removida (voltará a usar Yahoo).")
        except Exception as e:
            messagebox.showerror("Erro", str(e))

    def toggle_auto(self):
        self._auto = not self._auto
        self.btn_auto.config(text=f"⟳ Auto: {'ON' if self._auto else 'OFF'}")
        if self._auto:
            self.analisar_tudo()
        elif self._auto_job:
            self.root.after_cancel(self._auto_job); self._auto_job = None

    def analisar_tudo(self):
        self.rodar(chart=True, bt=True)

    def _set_status(self, s):
        self.status.config(text=s); self.root.update_idletasks()

    def rodar(self, chart, bt):
        par = self.par.get()
        try:
            payout = float(self.payout.get()); rlow = int(self.rlow.get()); rhigh = int(self.rhigh.get())
        except ValueError:
            messagebox.showerror("Parâmetros", "Payout/RSI inválidos."); return
        self.btn_all.config(state="disabled"); self._set_status(f"Baixando dados de {par}…")
        t = threading.Thread(target=self._worker, args=(par, chart, bt, payout, rlow, rhigh), daemon=True)
        t.start()

    def _worker(self, par, chart, bt, payout, rlow, rhigh):
        res = {"par": par, "chart": chart, "bt": bt}
        try:
            df, fonte = fx.baixar(par, horas=fx.HORAS)
            res["df"] = df; res["fonte"] = fonte
            res["stat"] = fx.estatistica(df, par)
            res["sent"], res["sent_err"] = fx.sentimento(fx.PARES[par])
            if bt:
                dfb, fb = fx.baixar(par, barras=3000)
                res["bt_r"] = fx.backtest(dfb, par, payout, rlow, rhigh); res["bt_fonte"] = fb
        except Exception as e:
            res["erro"] = f"{e}\n{traceback.format_exc()}"
        self.root.after(0, lambda: self._render(res))

    # ---------------------------------------------------------------- render
    def _render(self, res):
        self.btn_all.config(state="normal")
        if res.get("erro"):
            self._set_status("Erro."); messagebox.showerror("Falha na análise", res["erro"][:800]); return
        s = res["stat"]; self.txt.delete("1.0", "end")

        def line(t, tag=None): self.txt.insert("end", t + "\n", tag or ())
        line(f"ANÁLISE {res['par']}   (5min · últimas {fx.HORAS}h)", "h")
        line(f"Fonte: {res['fonte']}   Período: {s['ini']} -> {s['fim']} (UTC)")
        line(f"Velas: {s['velas']}   Preço: {s['preco']:.5f}   Var 72h: {s['var72']:+.1f} pips")
        line("")
        line("DIREÇÃO", "h")
        line(f"  Alta {s['alta']} ({s['pct_alta']:.1f}%) | Baixa {s['baixa']} | Doji {s['doji']}")
        line(f"  Range médio {s['range_medio']:.1f} pips (máx {s['range_max']:.1f}) | Corpo {s['corpo_medio']:.1f} pips")
        line("")
        line("INDICADORES", "h")
        line(f"  Tendência: {s['tend']}", "g" if "ALTA" in s['tend'] else "r" if "BAIXA" in s['tend'] else None)
        line(f"  EMA 9/21/50: {s['e9']:.5f} / {s['e21']:.5f} / {s['e50']:.5f}")
        rlab = "(sobrecompra)" if s['rsi'] >= 70 else "(sobrevenda)" if s['rsi'] <= 30 else ""
        line(f"  RSI {s['rsi']:.1f} {rlab}   MACD {s['macd_hist']:+.6f}   ATR {s['atr_pips']:.1f} pips")
        line("")
        line("% ALTA POR HORA (UTC)", "h")
        m = s["porhora"].sort_values(ascending=False)
        line("  Compradoras: " + ", ".join(f"{h:02d}h={v:.0f}%" for h, v in m.head(3).items()), "g")
        line("  Vendedoras : " + ", ".join(f"{h:02d}h={v:.0f}%" for h, v in m.tail(3).items()), "r")
        line("")
        line("SENTIMENTO DE NOTÍCIAS", "h")
        if res.get("sent_err"): line("  " + res["sent_err"])
        elif res.get("sent"):
            se = res["sent"]; line(f"  {se['n']} manchetes | tom geral: {fx.rot(se['geral'])}")
            for mo, (sc, n) in se["por"].items():
                tag = "g" if (sc or 0) >= .15 else "r" if (sc or 0) <= -.15 else None
                line(f"  {mo}: {fx.rot(sc)}  ({n} citam {mo})", tag)
        line("")
        if res.get("bt_r"):
            b = res["bt_r"]
            line("BACKTEST (RSI + Bollinger)", "h")
            line(f"  Fonte {res['bt_fonte']} | {b['barras']} velas | payout {b['payout']*100:.0f}%")
            line(f"  Trades {b['trades']} (UP {b['longs']}/DOWN {b['shorts']}) | Acertos {b['wins']} = {b['winrate']:.1f}%")
            line(f"  Break-even: {b['breakeven']:.1f}%")
            lucro = b['unidades'] > 0
            line(f"  Resultado: {b['unidades']:+.2f} unidades  ->  {'LUCRO' if lucro else 'PREJUÍZO'} no período",
                 "g" if lucro else "r")

        # gráfico
        if res.get("chart"):
            self._draw_chart(res["df"], res["par"])
            self.nb.select(self.tab_graf)
        self._set_status(f"OK · {res['fonte']} · {s['velas']} velas.")

        if self._auto:
            self._auto_job = self.root.after(300000, self.analisar_tudo)  # 5 min

    def _draw_chart(self, df, par):
        import mplfinance as mpf
        for w in self.graf_holder.winfo_children(): w.destroy()
        d = df.tail(200).copy(); fech = d["Close"]
        mid, up, lo = fx.bollinger(fech)
        ap = [
            mpf.make_addplot(fx.ema(fech, 9), color=ACC2, width=1),
            mpf.make_addplot(fx.ema(fech, 21), color="#E67E22", width=1),
            mpf.make_addplot(fx.ema(fech, 50), color="#8E44AD", width=1),
            mpf.make_addplot(up, color="#7f8c8d", width=.7, linestyle="--"),
            mpf.make_addplot(lo, color="#7f8c8d", width=.7, linestyle="--"),
            mpf.make_addplot(fx.rsi(fech), panel=1, color="#16a085", width=1, ylabel="RSI"),
        ]
        fig, _ = mpf.plot(d, type="candle", style="nightclouds", addplot=ap,
                          panel_ratios=(3, 1), returnfig=True,
                          title=f"{par}  5min · EMAs 9/21/50 · Bollinger · RSI", figscale=1.1)
        fig.set_facecolor(CARD)
        self._canvas = FigureCanvasTkAgg(fig, master=self.graf_holder)
        self._canvas.draw()
        self._canvas.get_tk_widget().pack(fill="both", expand=True)


def main():
    root = tk.Tk()
    app = ForexApp(root)
    if "--selftest" in sys.argv:
        root.after(400, root.destroy)   # abre e fecha p/ validar
    root.mainloop()


if __name__ == "__main__":
    main()

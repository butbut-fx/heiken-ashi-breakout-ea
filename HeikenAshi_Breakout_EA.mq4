//+------------------------------------------------------------------+
//|                   HeikenAshi_Breakout_EA.mq4                     |
//|        平均足ブレイクアウト × スムーズド平均足決済 EA               |
//|                       Version 1.00                               |
//+------------------------------------------------------------------+
//
// 【戦略概要】
//   通常の平均足（Heiken Ashi）でブレイクアウトエントリーを判断し、
//   スムーズド平均足（Smoothed Heiken Ashi）の色変わりで決済する。
//   トレンドフォロー型のブレイクアウト手法。
//
// 【買いエントリー条件（足確定後の次の始値で成行）】
//   1. 直近X本のHA最高値を、平均足の「実体」が上抜けして確定
//   2. 確定した平均足が陽線（HA_Close > HA_Open）
//   3. （オプション）N本連続陽線フィルター
//
// 【売りエントリー条件（足確定後の次の始値で成行）】
//   1. 直近X本のHA最安値を、平均足の「実体」が下抜けして確定
//   2. 確定した平均足が陰線（HA_Close < HA_Open）
//   3. （オプション）N本連続陰線フィルター
//
// 【損切り】
//   直近X本の最安値（買い）または最高値（売り）にバッファを加えた位置
//
// 【利益確定】
//   スムーズドHAの色反転（陰転/陽転）した足確定後の次の始値で全決済
//   ※通常HAの色変わりでは決済しない
//
// 【iCustomの注意点】
//   スムーズドHAのインジケーターによってパラメータ数・バッファ番号が異なります。
//   OnInit()内の GetSHA() 関数を、使用するインジケーターに合わせて変更してください。
//
//+------------------------------------------------------------------+
#property copyright "FX EA"
#property link      ""
#property version   "1.00"
#property strict

//====================================================================
// ■ 入力パラメータ（ストラテジーテスターおよびリアル口座で変更可能）
//====================================================================

//--- General Settings ---
input string  __Base__         = "======== General Settings ========";
input int     InpMagicNumber   = 12345;   // Magic Number
input int     InpSlippage      = 3;       // Slippage (points)
input double  InpLotSize       = 0.01;    // Lot Size

//--- Entry Settings ---
input string  __Entry__             = "======== Entry Settings ========";
input int     InpBreakoutPeriod     = 20;   // Breakout Period (bars)
input int     InpTradeDirection     = 0;    // Trade Direction (0=Both, 1=Buy Only, 2=Sell Only)
input bool    InpUseConFilter       = false; // Use Consecutive HA Filter
input int     InpConBars            = 3;    // Consecutive Bars (valid when filter=true)

//--- Stop Loss Settings ---
input string  __SL__           = "======== Stop Loss Settings ========";
input double  InpSLBufferPips  = 5.0;     // SL Buffer (pips)

//--- Smoothed Heiken Ashi Settings ---
input string  __SHA__              = "======== Smoothed HA Settings ========";
input string  InpSHA_File          = "Heiken_Ashi_Smoothed"; // Indicator File Name (no extension)
input int     InpSHA_MaMetod       = 2;   // MA Method 1 (0=SMA,1=EMA,2=SMMA,3=LWMA)
input int     InpSHA_MaPeriod      = 6;   // MA Period 1
input int     InpSHA_MaMetod2      = 3;   // MA Method 2
input int     InpSHA_MaPeriod2     = 2;   // MA Period 2
input int     InpSHA_OpenBuf       = 0;   // Open Buffer Index
input int     InpSHA_CloseBuf      = 1;   // Close Buffer Index

//====================================================================
// ■ グローバル変数
//====================================================================
datetime g_LastBarTime = 0;    // 最後に処理した足の時刻（1足1処理の制御用）
double   g_PipSize     = 0.0;  // 1pipのサイズ（Point の倍率）

//+------------------------------------------------------------------+
//| EA初期化（チャートにアタッチ時 / ターミナル起動時に実行）             |
//+------------------------------------------------------------------+
int OnInit()
{
   //--- 4桁/5桁ブローカーの自動判定
   //    EURUSD: 4桁=0.0001, 5桁=0.00001
   //    USDJPY: 4桁=0.01,   3桁=0.001
   if (Digits == 5 || Digits == 3)
      g_PipSize = Point * 10;  // 5桁・3桁ブローカー
   else
      g_PipSize = Point;       // 4桁・2桁ブローカー

   Print("=== HeikenAshi Breakout EA 起動 ===");
   Print("通貨ペア: ", Symbol(), " | 時間軸: ", Period(), "分 | 1pip=", g_PipSize);
   Print("マジックナンバー: ", InpMagicNumber, " | ロット: ", InpLotSize);
   Print("ブレイク期間: ", InpBreakoutPeriod, "本 | SLバッファ: ", InpSLBufferPips, "pips");
   Print("スムーズドHAファイル: ", InpSHA_File);

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| EA終了時の後処理                                                    |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   Comment("");  // チャートコメントをクリア
}

//+------------------------------------------------------------------+
//| メイン処理（新しいティックが来るたびに自動的に呼ばれる）              |
//+------------------------------------------------------------------+
void OnTick()
{
   //=========================================================
   // ステップ1: 足確定チェック
   //   Time[0]（現在足の開始時刻）が変わった = 新しい足が始まった
   //   = 前の足が確定した瞬間のみ以降の処理を行う
   //   これにより「足確定前の飛び乗りエントリー」を完全防止する
   //=========================================================
   if (Time[0] == g_LastBarTime) return;
   g_LastBarTime = Time[0];

   //=========================================================
   // ステップ2: 計算に必要なバー数の確認
   //   HA計算 + ブレイクアウト判定 + 連続フィルター分のデータが必要
   //=========================================================
   int requiredBars = InpBreakoutPeriod + InpConBars + 20;
   if (Bars < requiredBars)
   {
      Print("データ不足（現在: ", Bars, "本 | 必要: ", requiredBars, "本）");
      return;
   }

   //=========================================================
   // ステップ3: 平均足（HA）の値を配列に計算して格納する
   //   配列[0]=現在足（未確定）, [1]=最新確定足, [2]=2本前 ...
   //=========================================================
   double ha_open[], ha_close[], ha_high[], ha_low[];
   CalcHeikenAshi(ha_open, ha_close, ha_high, ha_low, requiredBars);

   //=========================================================
   // ステップ4: 保有ポジションの決済チェック（エントリーより優先）
   //   スムーズドHAの色が変わっていれば即決済する
   //=========================================================
   CheckExit();

   //=========================================================
   // ステップ5: エントリー条件チェック（ポジションなしの時のみ）
   //=========================================================
   if (!HasPosition())
      CheckEntry(ha_open, ha_close, ha_high, ha_low);
}

//+------------------------------------------------------------------+
//| 平均足（Heiken Ashi）の値を計算して配列に格納する                   |
//|                                                                   |
//| 計算式:                                                            |
//|   HA_Close[i] = ( Open[i] + High[i] + Low[i] + Close[i] ) / 4   |
//|   HA_Open[i]  = ( HA_Open[i+1] + HA_Close[i+1] ) / 2            |
//|   HA_High[i]  = Max( High[i], HA_Open[i], HA_Close[i] )         |
//|   HA_Low[i]   = Min( Low[i],  HA_Open[i], HA_Close[i] )         |
//|                                                                   |
//| 配列インデックスはshiftと同じ（[0]=現在足, [1]=最新確定足, ...）   |
//+------------------------------------------------------------------+
void CalcHeikenAshi(double &ha_open[],  double &ha_close[],
                    double &ha_high[],  double &ha_low[],
                    int    count)
{
   ArrayResize(ha_open,  count);
   ArrayResize(ha_close, count);
   ArrayResize(ha_high,  count);
   ArrayResize(ha_low,   count);

   // HA計算は「古い足 → 新しい足」の順に行う必要がある
   // MQL4の配列はshift形式（インデックス大 = 古い足）のため、
   // count-1（最古）から 0（最新）の順でループする

   int oldest = count - 1;  // 最古のバーのインデックス

   // 最古バーの初期値は実際のOHLCデータで近似する
   ha_close[oldest] = (Open[oldest] + High[oldest] + Low[oldest] + Close[oldest]) / 4.0;
   // 最古バーのOpenはさらに1本前があれば使い、なければ実際のOpen/Closeで代用
   if (oldest + 1 < Bars)
      ha_open[oldest] = (Open[oldest + 1] + Close[oldest + 1]) / 2.0;
   else
      ha_open[oldest] = (Open[oldest] + Close[oldest]) / 2.0;
   ha_high[oldest]  = MathMax(High[oldest], MathMax(ha_open[oldest], ha_close[oldest]));
   ha_low[oldest]   = MathMin(Low[oldest],  MathMin(ha_open[oldest], ha_close[oldest]));

   // 古い順から新しい順に向かって計算（oldest-1 → 0）
   for (int i = oldest - 1; i >= 0; i--)
   {
      ha_close[i] = (Open[i] + High[i] + Low[i] + Close[i]) / 4.0;
      ha_open[i]  = (ha_open[i+1] + ha_close[i+1]) / 2.0;
      ha_high[i]  = MathMax(High[i], MathMax(ha_open[i], ha_close[i]));
      ha_low[i]   = MathMin(Low[i],  MathMin(ha_open[i], ha_close[i]));
   }
}

//+------------------------------------------------------------------+
//| スムーズド平均足の Open/Close を iCustom で取得する                 |
//|                                                                   |
//| 【カスタマイズポイント】                                             |
//|   使用するスムーズドHAインジケーターのパラメータ数・種類に応じて      |
//|   この関数内の iCustom の引数を変更してください。                    |
//|   （例）パラメータが3つの場合:                                       |
//|     iCustom(NULL, 0, InpSHA_File,                                |
//|             InpSHA_Period, InpSHA_MAType, 追加パラメータ,          |
//|             buf, shift)                                           |
//|                                                                   |
//|   引数 shift: 何本前のバーの値を取得するか（1=最新確定足）           |
//|   引数 sha_o, sha_c: 取得した値を受け取る変数（参照渡し）           |
//|   戻り値: 取得成功=true / EMPTY_VALUE=false                       |
//+------------------------------------------------------------------+
bool GetSHA(int shift, double &sha_o, double &sha_c)
{
   // Heiken_Ashi_Smoothed.mq4 のパラメータ: MaMetod, MaPeriod, MaMetod2, MaPeriod2
   sha_o = iCustom(NULL, 0, InpSHA_File,
                   InpSHA_MaMetod, InpSHA_MaPeriod, InpSHA_MaMetod2, InpSHA_MaPeriod2,
                   InpSHA_OpenBuf,                 // ← Openバッファのインデックス
                   shift);                         // ← 何本前か

   sha_c = iCustom(NULL, 0, InpSHA_File,
                   InpSHA_MaMetod, InpSHA_MaPeriod, InpSHA_MaMetod2, InpSHA_MaPeriod2,
                   InpSHA_CloseBuf,                // ← Closeバッファのインデックス
                   shift);

   // EMPTY_VALUE が返ってきた場合はデータなし（計算不能）
   if (sha_o == EMPTY_VALUE || sha_c == EMPTY_VALUE) return false;
   return true;
}

//+------------------------------------------------------------------+
//| スムーズドHAが陽線（上昇・緑）かどうか判定する                      |
//| HA_Close > HA_Open のとき陽線と判定                               |
//+------------------------------------------------------------------+
bool IsSHA_Bull(int shift)
{
   double o, c;
   if (!GetSHA(shift, o, c)) return false;
   return (c > o);
}

//+------------------------------------------------------------------+
//| スムーズドHAが陰線（下降・赤）かどうか判定する                      |
//| HA_Close < HA_Open のとき陰線と判定                               |
//+------------------------------------------------------------------+
bool IsSHA_Bear(int shift)
{
   double o, c;
   if (!GetSHA(shift, o, c)) return false;
   return (c < o);
}

//+------------------------------------------------------------------+
//| エントリー条件チェックと発注                                         |
//+------------------------------------------------------------------+
void CheckEntry(double &ha_open[],  double &ha_close[],
                double &ha_high[],  double &ha_low[])
{
   //-------------------------------------------------------------
   // 【期間最高値・最安値の計算】
   //   shift=2 〜 shift=InpBreakoutPeriod+1 の範囲で計算する
   //   （shift=1 は判断対象の最新確定足なので除外する）
   //-------------------------------------------------------------
   double periodHigh = -DBL_MAX;
   double periodLow  =  DBL_MAX;

   for (int i = 2; i <= InpBreakoutPeriod + 1; i++)
   {
      if (i >= ArraySize(ha_high)) break;
      if (ha_high[i] > periodHigh) periodHigh = ha_high[i];
      if (ha_low[i]  < periodLow)  periodLow  = ha_low[i];
   }

   if (periodHigh == -DBL_MAX || periodLow == DBL_MAX) return;  // データ不足

   //-------------------------------------------------------------
   // 【最新確定足（shift=1）のHA情報を取得】
   //   実体の上端 = max(HA_Open, HA_Close)
   //   実体の下端 = min(HA_Open, HA_Close)
   //-------------------------------------------------------------
   double bodyTop    = MathMax(ha_open[1], ha_close[1]);  // 実体の上端（高い方）
   double bodyBottom = MathMin(ha_open[1], ha_close[1]);  // 実体の下端（低い方）
   bool   isBull1    = (ha_close[1] > ha_open[1]);        // 陽線かどうか
   bool   isBear1    = (ha_close[1] < ha_open[1]);        // 陰線かどうか

   //-------------------------------------------------------------
   // 【買いシグナル判定】
   //   条件1: HA実体の上端（bodyTop）が直近X本の最高値を上抜けした
   //   条件2: 確定した平均足が陽線
   //   条件3: （オプション）N本連続陽線フィルター
   //   条件4: InpTradeDirectionが0（両方）または1（買いのみ）
   //-------------------------------------------------------------
   bool buySignal = false;
   if (InpTradeDirection != 2 && bodyTop > periodHigh && isBull1)
   {
      if (InpUseConFilter)
         buySignal = IsConsecBull(ha_open, ha_close, 1, InpConBars);
      else
         buySignal = true;
   }

   //-------------------------------------------------------------
   // 【売りシグナル判定】
   //   条件1: HA実体の下端（bodyBottom）が直近X本の最安値を下抜けした
   //   条件2: 確定した平均足が陰線
   //   条件3: （オプション）N本連続陰線フィルター
   //   条件4: InpTradeDirectionが0（両方）または2（売りのみ）
   //-------------------------------------------------------------
   bool sellSignal = false;
   if (InpTradeDirection != 1 && bodyBottom < periodLow && isBear1)
   {
      if (InpUseConFilter)
         sellSignal = IsConsecBear(ha_open, ha_close, 1, InpConBars);
      else
         sellSignal = true;
   }

   //-------------------------------------------------------------
   // 【発注処理】
   //   OnTick()がTime[0]変化時のみ通過するため、
   //   ここに到達した時点の Ask/Bid は新しい足の始値と同等
   //-------------------------------------------------------------
   if (buySignal)
   {
      // 損切り = 直近期間の最安値（HA安値） - バッファ
      double sl = NormalizeDouble(periodLow - InpSLBufferPips * g_PipSize, Digits);

      int ticket = OrderSend(Symbol(), OP_BUY, InpLotSize,
                             Ask, InpSlippage, sl, 0,
                             "HA_BUY", InpMagicNumber, 0, clrBlue);
      if (ticket < 0)
         Print("[BUY] 注文失敗 | エラー=", GetLastError(),
               " Ask=", Ask, " SL=", sl,
               " periodHigh=", periodHigh);
      else
         Print("[BUY] 注文成功 | TKT=", ticket,
               " Ask=", Ask, " SL=", sl,
               " periodHigh=", periodHigh);
   }
   else if (sellSignal)
   {
      // 損切り = 直近期間の最高値（HA高値） + バッファ
      double sl = NormalizeDouble(periodHigh + InpSLBufferPips * g_PipSize, Digits);

      int ticket = OrderSend(Symbol(), OP_SELL, InpLotSize,
                             Bid, InpSlippage, sl, 0,
                             "HA_SELL", InpMagicNumber, 0, clrRed);
      if (ticket < 0)
         Print("[SELL] 注文失敗 | エラー=", GetLastError(),
               " Bid=", Bid, " SL=", sl,
               " periodLow=", periodLow);
      else
         Print("[SELL] 注文成功 | TKT=", ticket,
               " Bid=", Bid, " SL=", sl,
               " periodLow=", periodLow);
   }
}

//+------------------------------------------------------------------+
//| 決済条件チェック                                                    |
//|                                                                   |
//| 【決済ルール】                                                       |
//|   ・買いポジション: スムーズドHAが陰線（陽→陰に転換）したら決済       |
//|   ・売りポジション: スムーズドHAが陽線（陰→陽に転換）したら決済       |
//|   ・通常HAの色変わりでは決済しない（スムーズドHAのみで判断）          |
//|                                                                   |
//| 決済タイミング: 転換足確定後の新足始値（OnTick到達時点のAsk/Bid）    |
//+------------------------------------------------------------------+
void CheckExit()
{
   // shift=1（最新確定足）のスムーズドHA状態を取得
   bool sha_now_bull = IsSHA_Bull(1);  // 陽線（緑）かどうか
   bool sha_now_bear = IsSHA_Bear(1);  // 陰線（赤）かどうか

   // 保有ポジションを後ろからループ（決済中にインデックスがずれるのを防ぐ）
   for (int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if (!OrderSelect(i, SELECT_BY_POS, MODE_TRADES)) continue;
      if (OrderMagicNumber() != InpMagicNumber)        continue;
      if (OrderSymbol()      != Symbol())              continue;

      int    otype  = OrderType();
      int    ticket = OrderTicket();
      double lots   = OrderLots();

      bool shouldClose = false;
      string closeReason = "";

      if (otype == OP_BUY && sha_now_bear)
      {
         // 買いポジション保有中にスムーズドHAが陰転 → 利益確定（決済）
         shouldClose  = true;
         closeReason  = "スムーズドHA陰転（陽→陰）";
      }
      else if (otype == OP_SELL && sha_now_bull)
      {
         // 売りポジション保有中にスムーズドHAが陽転 → 利益確定（決済）
         shouldClose  = true;
         closeReason  = "スムーズドHA陽転（陰→陽）";
      }

      if (shouldClose)
      {
         // 買いの決済はBid、売りの決済はAskで執行
         double closePrice = (otype == OP_BUY) ? Bid : Ask;
         bool result = OrderClose(ticket, lots, closePrice, InpSlippage, clrYellow);

         if (!result)
            Print("[EXIT] 決済失敗 | TKT=", ticket,
                  " 理由=", closeReason, " エラー=", GetLastError());
         else
            Print("[EXIT] 決済成功 | TKT=", ticket,
                  " 理由=", closeReason, " 決済価格=", closePrice);
      }
   }
}

//+------------------------------------------------------------------+
//| このEAが管理するオープンポジションが存在するか確認する                |
//| true = ポジションあり, false = ポジションなし                       |
//+------------------------------------------------------------------+
bool HasPosition()
{
   for (int i = 0; i < OrdersTotal(); i++)
   {
      if (!OrderSelect(i, SELECT_BY_POS, MODE_TRADES)) continue;
      if (OrderMagicNumber() == InpMagicNumber &&
          OrderSymbol()      == Symbol())
         return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| 連続HA陽線チェック                                                  |
//| startShift から bars本分、すべてHA陽線かどうかを確認する             |
//| 例: startShift=1, bars=3 → shift1, 2, 3 がすべて陽線かチェック    |
//+------------------------------------------------------------------+
bool IsConsecBull(double &ha_open[], double &ha_close[],
                  int startShift, int bars)
{
   int arrSize = ArraySize(ha_close);
   for (int i = startShift; i < startShift + bars; i++)
   {
      if (i >= arrSize)                return false;  // データ不足
      if (ha_close[i] <= ha_open[i])   return false;  // 陰線があればNG
   }
   return true;  // すべて陽線
}

//+------------------------------------------------------------------+
//| 連続HA陰線チェック                                                  |
//| startShift から bars本分、すべてHA陰線かどうかを確認する             |
//+------------------------------------------------------------------+
bool IsConsecBear(double &ha_open[], double &ha_close[],
                  int startShift, int bars)
{
   int arrSize = ArraySize(ha_close);
   for (int i = startShift; i < startShift + bars; i++)
   {
      if (i >= arrSize)                return false;  // データ不足
      if (ha_close[i] >= ha_open[i])   return false;  // 陽線があればNG
   }
   return true;  // すべて陰線
}
//+------------------------------------------------------------------+

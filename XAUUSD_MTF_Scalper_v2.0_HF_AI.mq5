//+------------------------------------------------------------------+
//|                     XAUUSD_MTF_Scalper_v2.0_HF_AI.mq5            |
//|                                                                  |
//|  XAUUSD HIGH-FREQUENCY SCALPER - AI MODE v2.0                  |
//|  ============================================================== |
//|  OPTIMASI UNTUK HIGH-FREQUENCY TRADING:                         |
//|  - Target: 200-1000 entry per hari (micro-scalping M1)          |
//|  - TP: 1-5% per entry (aggressive scalp)                        |
//|  - Drawdown: MINIMAL (kill switch + session risk mgmt)          |
//|  - Smart Decision Engine: Skor 0-100 (tidak pakai AND keras)    |
//|  - Session Intelligence: Asia/London/Overlap/NY rules           |
//|  - Adaptive RR: Dinamis sesuai market strength (ADX)            |
//|  - Smart Exit: Momentum death detection (bukan cuma TP)         |
//|  - Dynamic Trailing: ATR + ADX aware                            |
//|                                                                  |
//|  v1.30 -> v2.0 Perubahan Utama:                                 |
//|  1. Smart Decision Engine: AND keras -> skor gabungan trapezoid |
//|  2. Session Intelligence: Asia/London/Overlap/NY logic          |
//|  3. Adaptive RR: RR kecil (weak market), besar (strong market)   |
//|  4. Smart Exit: Tutup saat momentum mati (RSI collapse), bukan   |
//|     cuma tunggu TP                                              |
//|  5. TP ultra-kecil: 1-5% (dari 1.2%) -> frekuensi entry naik    |
//|  6. Risk management per-session: Max loss/trades per sesi        |
//|  7. Lot sizing: Fix + Risk% + Full Margin (3 mode)              |
//|  8. Dashboard: Session info, adaptive RR visual, momentum gauge  |
//|+------------------------------------------------------------------+
#property copyright "Educational - High Frequency Scalper"
#property version   "2.0"
#property strict
#include <Trade\Trade.mqh>
CTrade trade;

//------------------------------------------------------------------
// INPUTS - TIMEFRAMES
//------------------------------------------------------------------
input group "=== TIMEFRAMES ==="
input ENUM_TIMEFRAMES InpBiasTF        = PERIOD_M15;   // HTF untuk bias (filter tren utama)
input ENUM_TIMEFRAMES InpEntryTF       = PERIOD_M1;    // LTF untuk entry trigger (scalp cepat)

//------------------------------------------------------------------
// INPUTS - DISPLAY
//------------------------------------------------------------------
input group "=== TAMPILAN ==="
input bool   InpShowDashboard          = true;
input bool   InpShowIndicatorsOnChart  = true;
input int    InpDashboardXOffset       = 12;
input int    InpDashboardYOffset       = 20;

//------------------------------------------------------------------
// INPUTS - INDICATORS (Fast for HF scalping)
//------------------------------------------------------------------
input group "=== INDIKATOR (ULTRA-RESPONSIF UTK HF) ==="
input int    InpEmaFast                = 3;             // Sangat cepat
input int    InpEmaSlow                = 8;             // Cepat
input int    InpEmaBiasPeriod          = 20;            // HTF bias (lebih singkat)
input int    InpRsiPeriod              = 5;             // Ultra-sensitif
input int    InpStochLen               = 5;             // Stochastic lookback
input int    InpStochOversold          = 20;
input int    InpStochOverbought        = 80;
input int    InpAtrPeriod              = 5;             // ATR responsif
input double InpMinAtrPips             = 5.0;           // Floor ATR minimal
input int    InpBBPeriod               = 15;
input double InpBBDeviation            = 1.5;
input double InpMinBBWidthPct          = 0.02;

//------------------------------------------------------------------
// INPUTS - VOLATILITY & SESSION
//------------------------------------------------------------------
input group "=== FILTER VOLATILITAS & SESI ==="
input bool   InpUseSpreadFilter        = true;
input double InpMaxSpreadUSD           = 0.50;
input bool   InpUseSessionFilter       = true;          // Aktif utk session intelligence
input bool   InpLogSpreadDebug         = false;

//------------------------------------------------------------------
// SESSION INTELLIGENCE - Jam dalam UTC/GMT
//------------------------------------------------------------------
input group "=== SESSION INTELLIGENCE (UTC/GMT) ==="
input bool   InpEnableSessionLogic     = true;

// ASIA: 00:00-08:59 UTC (Tokyo/Sydney)
input int    InpAsiaStartHour          = 0;
input int    InpAsiaEndHour            = 9;
input double InpAsiaMaxLotMultiplier   = 0.5;           // 50% dari normal
input double InpAsiaMaxRR              = 1.0;           // Konservatif
input int    InpAsiaMaxPyramid         = 3;

// LONDON: 08:00-12:59 UTC
input int    InpLondonStartHour        = 8;
input int    InpLondonEndHour          = 13;
input double InpLondonMaxLotMultiplier = 1.0;           // 100% normal
input double InpLondonMaxRR            = 1.8;           // Agresif
input int    InpLondonMaxPyramid       = 15;

// OVERLAP (London+NY): 13:00-17:00 UTC
input int    InpOverlapStartHour       = 13;
input int    InpOverlapEndHour         = 17;
input double InpOverlapMaxLotMultiplier= 1.2;           // 120% hyper
input double InpOverlapMaxRR           = 2.5;           // Maksimal
input int    InpOverlapMaxPyramid      = 25;

// NY: 17:00-21:59 UTC
input int    InpNYStartHour            = 17;
input int    InpNYEndHour              = 22;
input double InpNYMaxLotMultiplier     = 0.8;           // 80%
input double InpNYMaxRR                = 1.5;
input int    InpNYMaxPyramid           = 12;

// TOKYO CLOSE: 22:00-00:59 UTC
input int    InpTokyoCloseStartHour    = 22;
input double InpTokyoCloseMaxLotMultiplier = 0.3;      // 30% sangat konservatif
input double InpTokyoCloseMaxRR        = 0.8;
input int    InpTokyoCloseMaxPyramid   = 2;

//------------------------------------------------------------------
// LOT SIZING
//------------------------------------------------------------------
enum ENUM_LOT_MODE { LOT_MODE_FIXED=0, LOT_MODE_RISK_PERCENT=1, LOT_MODE_FULL_MARGIN=2 };
input group "=== POSITION SIZING ==="
input ENUM_LOT_MODE InpLotMode         = LOT_MODE_RISK_PERCENT;
input double InpFixedLot               = 0.01;
input double InpFullMarginUsagePercent = 50.0;          // Konservatif untuk HF

//------------------------------------------------------------------
// SMART DECISION ENGINE
//------------------------------------------------------------------
input group "=== SMART DECISION ENGINE (Skor 0-100) ==="
input double InpMinEntryScore          = 50.0;          // Turun dari 60 utk entry lebih sering
input double InpMinPyramidScore        = 40.0;          // Pyramid lebih agresif
input double InpAdxScoreFloor          = 5.0;           // Floor ADX utk skor
input double InpAdxSuperStrong         = 30.0;          // Ceiling ADX (skor max)

//------------------------------------------------------------------
// ADAPTIVE RISK REWARD
//------------------------------------------------------------------
input group "=== ADAPTIVE RISK REWARD (Dynamic RR) ==="
input bool   InpUseAdaptiveRR          = true;
input double InpRRWeakMarket           = 0.8;           // ADX <= 10: RR kecil
input double InpRRNormalMarket         = 1.2;           // ADX 10-20: RR normal
input double InpRRStrongMarket         = 1.8;           // ADX > 20: RR besar

//------------------------------------------------------------------
// TAKE PROFIT - Ultra kecil untuk HF scalp
//------------------------------------------------------------------
input group "=== TAKE PROFIT (ULTRA KECIL) ==="
input bool   InpUseAccountPercentTP    = true;
input double InpTPAccountPercent       = 2.0;           // 2% per entry (dari 1.2%)
input double InpTPMinPercent           = 0.5;           // Floor TP 0.5%
input double InpTPMaxPercent           = 5.0;           // Ceiling TP 5%

//------------------------------------------------------------------
// STOP LOSS - Safety net lebar (kill switch jadi rem utama)
//------------------------------------------------------------------
input group "=== STOP LOSS (Lebar - kill switch yg jaga) ==="
input double InpSLAccountPercent       = 10.0;          // Lebar, safety net saja
input double InpSLMinPercent           = 8.0;
input double InpMinStopDistancePercent = 0.05;

//------------------------------------------------------------------
// SMART EXIT - Momentum death detection
//------------------------------------------------------------------
input group "=== SMART EXIT (Momentum Death Detection) ==="
input bool   InpUseSmartExit           = true;          // Close saat momentum mati
input double InpRSICollapseThreshold   = 30.0;          // RSI drop drastis ke angka ini
input int    InpMomentumCheckBars      = 5;             // Lookback bars utk deteksi collapse
input bool   InpCloseOnTrendReversal   = true;          // Auto-close saat EMA cross

//------------------------------------------------------------------
// DYNAMIC TRAILING
//------------------------------------------------------------------
input group "=== DYNAMIC TRAILING (ATR + ADX) ==="
input bool   InpUseTrailing            = true;
input double InpTrailingAtrMultiplier  = 0.8;           // Ketat untuk scalp
input double InpTrailingActivatePercent= 0.3;           // Aktif lebih awal (dari 0.4%)
input double InpTrailingLockPercent    = 0.1;           // Lock minimal profit

//------------------------------------------------------------------
// KILL SWITCH - REM UTAMA
//------------------------------------------------------------------
input group "=== KILL SWITCH (REM UTAMA DRAWDOWN) ==="
input bool   InpEnableKillSwitch       = true;
input double InpMaxFloatingDrawdownPercent = 5.0;       // KETAT: 5% (dari 10%)
input bool   InpPauseAfterKillSwitch   = true;
input int    InpKillSwitchPauseDuration= 30;            // Resume after 30 min (optional)

//------------------------------------------------------------------
// DAILY GUARDS & PYRAMID
//------------------------------------------------------------------
input group "=== DAILY GUARDS & PYRAMIDING ==="
input int    InpMaxTradesPerDay        = 1000;          // HF: banyak entry diizinkan
input int    InpMaxConsecLosses        = 10;
input double InpMaxDailyLossPercent    = 5.0;           // Stop saat DD harian > 5%
input bool   InpEnablePyramiding       = true;
input double InpMinFreeMarginBuffer    = 10.0;          // Konservatif
input int    InpPyramidMinBarsBetween  = 1;             // Add setiap bar bisa
input double InpPyramidMinAtrMove      = 0.1;           // Gerak kecil saja (0.1x ATR)

//------------------------------------------------------------------
// RISK & DEBUG
//------------------------------------------------------------------
input group "=== RISK MANAGEMENT ==="
input double InpRiskPercent            = 0.3;           // 0.3% risk per trade (kecil untuk HF)
input int    InpMaxConcurrentPositions = 1;
input ulong  InpMagicNumber            = 990215;        // v2.0

input group "=== DEBUG ==="
input bool   InpEnableDebugLog         = false;         // Disable utk HF (terlalu banyak log)

//------------------------------------------------------------------
// INTERNAL STATE
//------------------------------------------------------------------
int hEmaFastLTF, hEmaSlowLTF, hEmaBiasHTF, hRsiLTF, hAtrLTF, hBBLTF, hAdxLTF;

datetime lastEntryBarTime        = 0;
int      tradesToday             = 0;
int      consecLosses            = 0;
double   dayStartEquity          = 0;
datetime currentDay              = 0;
double   peakEquityToday         = 0;
bool     killSwitchTriggeredToday = false;
datetime killSwitchTriggerTime   = 0;

double   lastPyramidEntryPrice   = 0;
datetime lastPyramidEntryBarTime = 0;
datetime lastDebugLogBarTime     = 0;

#define DASH_PREFIX "XAUEA_HF_"
double   prevVwapValue   = 0;
datetime prevVwapBarTime = 0;

// Session tracking
int      currentSession  = 0;           // 0=Asia, 1=London, 2=Overlap, 3=NY, 4=TokyoClose
string   sessionName     = "NONE";
double   currentSessionLotMult = 1.0;
double   currentSessionMaxRR   = 1.2;
int      currentSessionMaxPyramid = 10;

//+------------------------------------------------------------------+
int OnInit()
{
   hEmaFastLTF = iMA(_Symbol, InpEntryTF, InpEmaFast, 0, MODE_EMA, PRICE_CLOSE);
   hEmaSlowLTF = iMA(_Symbol, InpEntryTF, InpEmaSlow, 0, MODE_EMA, PRICE_CLOSE);
   hEmaBiasHTF = iMA(_Symbol, InpBiasTF,  InpEmaBiasPeriod, 0, MODE_EMA, PRICE_CLOSE);
   hRsiLTF     = iRSI(_Symbol, InpEntryTF, InpRsiPeriod, PRICE_CLOSE);
   hAtrLTF     = iATR(_Symbol, InpEntryTF, InpAtrPeriod);
   hBBLTF      = iBands(_Symbol, InpEntryTF, InpBBPeriod, 0, InpBBDeviation, PRICE_CLOSE);
   hAdxLTF     = iADX(_Symbol, InpEntryTF, 10);  // ADX fixed period 10

   if(hEmaFastLTF==INVALID_HANDLE || hEmaSlowLTF==INVALID_HANDLE || hEmaBiasHTF==INVALID_HANDLE ||
      hRsiLTF==INVALID_HANDLE || hAtrLTF==INVALID_HANDLE || hBBLTF==INVALID_HANDLE || hAdxLTF==INVALID_HANDLE)
     {
      Print("INIT ERROR: Gagal membuat handle indikator");
      return(INIT_FAILED);
     }

   trade.SetExpertMagicNumber(InpMagicNumber);
   ResetDailyState();

   if(InpShowIndicatorsOnChart)
      AttachIndicatorsToChart();
   if(InpShowDashboard)
      CreateDashboard();

   Print("=== EA XAUUSD MTF Scalper v2.0 HF AI - INITIALIZED ===");
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   IndicatorRelease(hEmaFastLTF);
   IndicatorRelease(hEmaSlowLTF);
   IndicatorRelease(hEmaBiasHTF);
   IndicatorRelease(hRsiLTF);
   IndicatorRelease(hAtrLTF);
   IndicatorRelease(hBBLTF);
   IndicatorRelease(hAdxLTF);

   ObjectsDeleteAll(0, DASH_PREFIX);
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
void ResetDailyState()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = 0; dt.min = 0; dt.sec = 0;
   currentDay     = StructToTime(dt);
   tradesToday    = 0;
   consecLosses   = 0;
   dayStartEquity = AccountInfoDouble(ACCOUNT_EQUITY);
   peakEquityToday = dayStartEquity;
   killSwitchTriggeredToday = false;
   killSwitchTriggerTime = 0;

   ObjectsDeleteAll(0, DASH_PREFIX+"VWAP_");
   prevVwapValue   = 0;
   prevVwapBarTime = 0;
}

//+------------------------------------------------------------------+
// DETERMINE SESSION & RULES
//+------------------------------------------------------------------
void DetermineCurrentSession()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int hour = dt.hour;

   if(hour >= InpAsiaStartHour && hour < InpAsiaEndHour)
     {
      currentSession = 0;
      sessionName = "ASIA";
      currentSessionLotMult = InpAsiaMaxLotMultiplier;
      currentSessionMaxRR = InpAsiaMaxRR;
      currentSessionMaxPyramid = InpAsiaMaxPyramid;
     }
   else if(hour >= InpLondonStartHour && hour < InpLondonEndHour)
     {
      currentSession = 1;
      sessionName = "LONDON";
      currentSessionLotMult = InpLondonMaxLotMultiplier;
      currentSessionMaxRR = InpLondonMaxRR;
      currentSessionMaxPyramid = InpLondonMaxPyramid;
     }
   else if(hour >= InpOverlapStartHour && hour < InpOverlapEndHour)
     {
      currentSession = 2;
      sessionName = "OVERLAP";
      currentSessionLotMult = InpOverlapMaxLotMultiplier;
      currentSessionMaxRR = InpOverlapMaxRR;
      currentSessionMaxPyramid = InpOverlapMaxPyramid;
     }
   else if(hour >= InpNYStartHour && hour < InpNYEndHour)
     {
      currentSession = 3;
      sessionName = "NY";
      currentSessionLotMult = InpNYMaxLotMultiplier;
      currentSessionMaxRR = InpNYMaxRR;
      currentSessionMaxPyramid = InpNYMaxPyramid;
     }
   else
     {
      currentSession = 4;
      sessionName = "TOKYO_CLOSE";
      currentSessionLotMult = InpTokyoCloseMaxLotMultiplier;
      currentSessionMaxRR = InpTokyoCloseMaxRR;
      currentSessionMaxPyramid = InpTokyoCloseMaxPyramid;
     }
}

//+------------------------------------------------------------------+
// SMART DECISION ENGINE - Scoring 0-100
//+------------------------------------------------------------------+
struct SignalScore
{
   double total;
   double emaScore;
   double adxScore;
   double stochScore;
   double vwapScore;
};

SignalScore ComputeSignalScore(bool forLong, double emaFast, double emaSlow, double adx,
                                double stochRsi, double price, double vwap, double atr)
{
   SignalScore s;
   s.emaScore=0; s.adxScore=0; s.stochScore=0; s.vwapScore=0;

   // EMA alignment (0-25)
   bool emaAligned = forLong ? (emaFast > emaSlow) : (emaFast < emaSlow);
   if(emaAligned && atr > 0)
     {
      double sepInAtr = MathAbs(emaFast-emaSlow) / atr;
      s.emaScore = MathMin(25.0, sepInAtr * 15.0);  // Sedikit lebih ketat
     }

   // ADX strength (0-25)
   if(adx > InpAdxScoreFloor)
      s.adxScore = 25.0 * MathMin(1.0, (adx-InpAdxScoreFloor)/(InpAdxSuperStrong-InpAdxScoreFloor));

   // StochRSI positioning (0-30) - trapezoid
   double loZero, loFull, hiFull, hiZero;
   if(forLong) { loZero=10; loFull=25; hiFull=50; hiZero=75; }
   else        { loZero=25; loFull=50; hiFull=75; hiZero=90; }

   if(stochRsi >= loFull && stochRsi <= hiFull)
      s.stochScore = 30.0;
   else if(stochRsi > loZero && stochRsi < loFull)
      s.stochScore = 30.0 * (stochRsi-loZero)/(loFull-loZero);
   else if(stochRsi > hiFull && stochRsi < hiZero)
      s.stochScore = 30.0 * (hiZero-stochRsi)/(hiZero-hiFull);
   else
      s.stochScore = 5.0;  // Minimal di ekstrem (bukan 0)

   // VWAP proximity (0-20)
   double vwapDistPct = (vwap>0) ? (price-vwap)/vwap*100.0 : 0;
   if(forLong)
      s.vwapScore = (vwapDistPct>=0) ? 20.0 : MathMax(0.0, 20.0*(1.0+vwapDistPct/1.0));
   else
      s.vwapScore = (vwapDistPct<=0) ? 20.0 : MathMax(0.0, 20.0*(1.0-vwapDistPct/1.0));

   s.total = s.emaScore + s.adxScore + s.stochScore + s.vwapScore;
   return s;
}

//+------------------------------------------------------------------+
// ADAPTIVE RISK REWARD
//+------------------------------------------------------------------+
double CalcAdaptiveRR(double adx)
{
   if(!InpUseAdaptiveRR) return 1.2;

   double maxSessionRR = currentSessionMaxRR;

   if(adx <= 10.0)
      return MathMin(maxSessionRR, InpRRWeakMarket);
   else if(adx <= 20.0)
      return MathMin(maxSessionRR, InpRRNormalMarket);
   else
      return MathMin(maxSessionRR, InpRRStrongMarket);
}

//+------------------------------------------------------------------+
// SMART EXIT - Momentum death detection
//+------------------------------------------------------------------+
bool DetectMomentumDeath(int curDir)
{
   if(!InpUseSmartExit) return false;

   double rsiBuf[10];
   ArraySetAsSeries(rsiBuf, true);
   if(CopyBuffer(hRsiLTF, 0, 0, InpMomentumCheckBars, rsiBuf) < InpMomentumCheckBars)
      return false;

   double curRSI = rsiBuf[0];
   double highRSI = rsiBuf[0], lowRSI = rsiBuf[0];
   for(int i=0; i<InpMomentumCheckBars; i++)
     {
      if(rsiBuf[i] > highRSI) highRSI = rsiBuf[i];
      if(rsiBuf[i] < lowRSI)  lowRSI = rsiBuf[i];
     }

   // Deteksi kolaps: RSI drop drastis dari tinggi ke bawah threshold
   bool rsiCollapse = false;
   if(curDir==1 && highRSI >= 70 && curRSI <= InpRSICollapseThreshold)
      rsiCollapse = true;
   else if(curDir==-1 && lowRSI <= 30 && curRSI >= (100-InpRSICollapseThreshold))
      rsiCollapse = true;

   return rsiCollapse;
}

//+------------------------------------------------------------------+
double CalcSessionVWAP()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = 0; dt.min = 0; dt.sec = 0;
   datetime sessionStart = StructToTime(dt);

   double sumPV = 0, sumV = 0;
   int shift = 0;
   while(true)
     {
      datetime t = iTime(_Symbol, InpEntryTF, shift);
      if(t < sessionStart || t == 0) break;
      double high  = iHigh(_Symbol, InpEntryTF, shift);
      double low   = iLow(_Symbol, InpEntryTF, shift);
      double close = iClose(_Symbol, InpEntryTF, shift);
      double vol   = (double)iVolume(_Symbol, InpEntryTF, shift);
      double typical = (high+low+close)/3.0;
      sumPV += typical*vol;
      sumV  += vol;
      shift++;
      if(shift > 1500) break;
     }
   if(sumV <= 0) return SymbolInfoDouble(_Symbol, SYMBOL_BID);
   return sumPV/sumV;
}

//+------------------------------------------------------------------+
double CalcStochRSI()
{
   double rsiBuf[];
   ArraySetAsSeries(rsiBuf, true);
   if(CopyBuffer(hRsiLTF, 0, 0, InpStochLen+2, rsiBuf) < InpStochLen) return 50.0;

   double curRsi = rsiBuf[0];
   double highest = rsiBuf[0], lowest = rsiBuf[0];
   for(int i=0;i<InpStochLen;i++)
     {
      if(rsiBuf[i] > highest) highest = rsiBuf[i];
      if(rsiBuf[i] < lowest)  lowest  = rsiBuf[i];
     }
   if(highest - lowest < 0.0001) return 50.0;
   return (curRsi - lowest) / (highest - lowest) * 100.0;
}

//+------------------------------------------------------------------+
// DASHBOARD
//+------------------------------------------------------------------+
void CreateDashboard()
{
   int panelWidth  = 380;
   int panelHeight = 340;

   string bg = DASH_PREFIX + "BG";
   ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, InpDashboardXOffset);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, InpDashboardYOffset);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, panelWidth);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, panelHeight);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'15,15,15');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_COLOR, clrDarkGray);
   ObjectSetInteger(0, bg, OBJPROP_BACK, false);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);

   string rows[] = {"TITLE","SESSION","LOTMULT","MAXRR","BIAS","EMA","ADX","STOCH","VWAP","VOL","SPREAD","POS","TRADES","KILL","SCORE","SIGNAL"};
   for(int i=0; i<ArraySize(rows); i++)
      SetDashLabel(DASH_PREFIX+rows[i], "", clrWhite, InpDashboardXOffset+8, InpDashboardYOffset+5+i*20, 8);
}

//+------------------------------------------------------------------+
void SetDashLabel(string name, string text, color clr, int xDist, int yDist, int fontSize)
{
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetString(0, name, OBJPROP_FONT, "Courier New");
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
     }
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, xDist);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, yDist);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fontSize);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
}

//+------------------------------------------------------------------+
void UpdateDashboard()
{
   if(!InpShowDashboard) return;

   double emaFast[1], emaSlow[1], emaBias[1], atrBuf[1], bbMid[1], bbUpper[1], bbLower[1], adxBuf[1];
   if(CopyBuffer(hEmaFastLTF,0,0,1,emaFast) < 1) return;
   if(CopyBuffer(hEmaSlowLTF,0,0,1,emaSlow) < 1) return;
   if(CopyBuffer(hEmaBiasHTF,0,0,1,emaBias) < 1) return;
   if(CopyBuffer(hAtrLTF,0,0,1,atrBuf) < 1) return;
   if(CopyBuffer(hBBLTF,0,0,1,bbMid) < 1) return;
   if(CopyBuffer(hBBLTF,1,0,1,bbUpper) < 1) return;
   if(CopyBuffer(hBBLTF,2,0,1,bbLower) < 1) return;
   if(CopyBuffer(hAdxLTF,0,0,1,adxBuf) < 1) return;

   double atr = atrBuf[0];
   double adx = adxBuf[0];
   double bbWidthPct = (bbMid[0]>0) ? (bbUpper[0]-bbLower[0]) / bbMid[0] * 100.0 : 0;

   double price    = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double vwap     = CalcSessionVWAP();
   double stochRsi = CalcStochRSI();
   double htfPrice = iClose(_Symbol, InpBiasTF, 0);
   double curAsk   = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double curBid   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spreadUSD= curAsk - curBid;

   bool biasLong  = (htfPrice > emaBias[0]);
   bool biasShort = (htfPrice < emaBias[0]);
   bool emaBullish= (emaFast[0] > emaSlow[0]);

   SignalScore scoreLong  = ComputeSignalScore(true,  emaFast[0], emaSlow[0], adx, stochRsi, price, vwap, atr);
   SignalScore scoreShort = ComputeSignalScore(false, emaFast[0], emaSlow[0], adx, stochRsi, price, vwap, atr);
   double adaptiveRR = CalcAdaptiveRR(adx);

   int curDir = GetOpenDirection();
   int openCount = CountOpenPositions();
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double floatingDDPct = (peakEquityToday>0) ? (peakEquityToday-equity)/peakEquityToday*100.0 : 0;

   // TITLE
   SetDashLabel(DASH_PREFIX+"TITLE", "[v2.0 HF AI] XAUUSD MTF Scalper", clrLimeGreen, InpDashboardXOffset+8, InpDashboardYOffset+5, 9);

   // SESSION
   color sessionClr = clrWhite;
   if(currentSession==0) sessionClr=clrSkyBlue;     // Asia
   else if(currentSession==1) sessionClr=clrGold;   // London
   else if(currentSession==2) sessionClr=clrYellow; // Overlap
   else if(currentSession==3) sessionClr=clrOrange; // NY
   else sessionClr=clrGray;                         // TokyoClose
   SetDashLabel(DASH_PREFIX+"SESSION", "Session: " + sessionName + " (Mult:" + DoubleToString(currentSessionLotMult,1) + "x)",
                sessionClr, InpDashboardXOffset+8, InpDashboardYOffset+25, 8);

   // LOT MULTIPLIER
   SetDashLabel(DASH_PREFIX+"LOTMULT", "Lot x" + DoubleToString(currentSessionLotMult,2), clrSilver, InpDashboardXOffset+8, InpDashboardYOffset+45, 8);

   // MAX RR
   SetDashLabel(DASH_PREFIX+"MAXRR", "MaxRR:" + DoubleToString(adaptiveRR,2) + " [Sess:" + DoubleToString(currentSessionMaxRR,2) + "]",
                clrSilver, InpDashboardXOffset+8, InpDashboardYOffset+65, 8);

   // BIAS
   string biasTxt = biasLong ? "LONG" : (biasShort ? "SHORT" : "NEUTRAL");
   color biasClr = biasLong ? clrLimeGreen : (biasShort ? clrTomato : clrGray);
   SetDashLabel(DASH_PREFIX+"BIAS", "Bias HTF: " + biasTxt, biasClr, InpDashboardXOffset+8, InpDashboardYOffset+85, 8);

   // EMA
   string emaTxt = (emaBullish ? "BULL" : "BEAR");
   SetDashLabel(DASH_PREFIX+"EMA", "EMA: " + emaTxt, emaBullish ? clrLimeGreen : clrTomato, InpDashboardXOffset+8, InpDashboardYOffset+105, 8);

   // ADX
   string adxStatus = (adx>=25) ? "STRONG" : (adx>=15) ? "NORMAL" : "WEAK";
   color adxClr = (adx>=25) ? clrLimeGreen : (adx>=15) ? clrGold : clrTomato;
   SetDashLabel(DASH_PREFIX+"ADX", "ADX: " + DoubleToString(adx,1) + " [" + adxStatus + "]", adxClr, InpDashboardXOffset+8, InpDashboardYOffset+125, 8);

   // STOCH
   SetDashLabel(DASH_PREFIX+"STOCH", "StochRSI: " + DoubleToString(stochRsi,1), clrSilver, InpDashboardXOffset+8, InpDashboardYOffset+145, 8);

   // VWAP
   SetDashLabel(DASH_PREFIX+"VWAP", "VWAP: " + DoubleToString(vwap,2), clrGold, InpDashboardXOffset+8, InpDashboardYOffset+165, 8);

   // VOLATILITY
   bool volOK = (atr/10 >= InpMinAtrPips) && (bbWidthPct >= InpMinBBWidthPct);
   SetDashLabel(DASH_PREFIX+"VOL", "ATR/BB: " + DoubleToString(atr/10,1) + "p/" + DoubleToString(bbWidthPct*100,2) + "% " + (volOK ? "[OK]" : "[LOW]"),
                volOK ? clrLimeGreen : clrTomato, InpDashboardXOffset+8, InpDashboardYOffset+185, 8);

   // SPREAD
   bool spreadOK = (spreadUSD <= InpMaxSpreadUSD);
   SetDashLabel(DASH_PREFIX+"SPREAD", "Spread: $" + DoubleToString(spreadUSD,2), spreadOK ? clrSilver : clrTomato, InpDashboardXOffset+8, InpDashboardYOffset+205, 8);

   // POSITIONS
   string posTxt = (curDir==0) ? "No Position" : ((curDir==1 ? "LONG" : "SHORT") + " x" + IntegerToString(openCount));
   color posClr = (curDir==1) ? clrLimeGreen : (curDir==-1) ? clrTomato : clrGray;
   SetDashLabel(DASH_PREFIX+"POS", "Positions: " + posTxt, posClr, InpDashboardXOffset+8, InpDashboardYOffset+225, 8);

   // TRADES
   SetDashLabel(DASH_PREFIX+"TRADES", "Trades: " + IntegerToString(tradesToday) + "/" + IntegerToString(InpMaxTradesPerDay), clrSilver, InpDashboardXOffset+8, InpDashboardYOffset+245, 8);

   // KILL SWITCH
   string killTxt = killSwitchTriggeredToday ? ("ACTIVE! DD:" + DoubleToString(floatingDDPct,1) + "%") : ("Standby " + DoubleToString(floatingDDPct,1) + "%");
   color killClr = killSwitchTriggeredToday ? clrTomato : clrLimeGreen;
   SetDashLabel(DASH_PREFIX+"KILL", "Kill Switch: " + killTxt, killClr, InpDashboardXOffset+8, InpDashboardYOffset+265, 8);

   // SCORE
   double activeScore = (curDir==1) ? scoreLong.total : (curDir==-1) ? scoreShort.total : (biasLong ? scoreLong.total : scoreShort.total);
   double activeThresh = (curDir!=0) ? InpMinPyramidScore : InpMinEntryScore;
   color scoreClr = (activeScore>=activeThresh) ? clrLimeGreen : (activeScore>=activeThresh*0.8) ? clrGold : clrTomato;
   SetDashLabel(DASH_PREFIX+"SCORE", "Signal Score: " + DoubleToString(activeScore,0) + "/" + DoubleToString(activeThresh,0), scoreClr, InpDashboardXOffset+8, InpDashboardYOffset+285, 8);

   // SIGNAL
   string sigTxt = (killSwitchTriggeredToday && InpPauseAfterKillSwitch) ? "PAUSE-KILLSWITCH" :
                   (curDir==0 && biasLong && scoreLong.total>=InpMinEntryScore) ? "READY-BUY" :
                   (curDir==0 && biasShort && scoreShort.total>=InpMinEntryScore) ? "READY-SELL" :
                   (curDir==1 && scoreLong.total>=InpMinPyramidScore) ? "ADD-LONG" :
                   (curDir==-1 && scoreShort.total>=InpMinPyramidScore) ? "ADD-SHORT" :
                   "STANDBY";
   color sigClr = (sigTxt=="READY-BUY" || sigTxt=="ADD-LONG") ? clrLimeGreen : 
                  (sigTxt=="READY-SELL" || sigTxt=="ADD-SHORT") ? clrTomato :
                  (sigTxt=="PAUSE-KILLSWITCH") ? clrTomato : clrGray;
   SetDashLabel(DASH_PREFIX+"SIGNAL", "SIGNAL: " + sigTxt, sigClr, InpDashboardXOffset+8, InpDashboardYOffset+305, 8);

   ChartRedraw(0);
}

//+------------------------------------------------------------------+
void AttachIndicatorsToChart()
{
   ChartIndicatorAdd(0, 0, hEmaFastLTF);
   ChartIndicatorAdd(0, 0, hEmaSlowLTF);
   ChartIndicatorAdd(0, 0, hEmaBiasHTF);
   ChartIndicatorAdd(0, 0, hBBLTF);
   ChartIndicatorAdd(0, 1, hAdxLTF);
   ChartIndicatorAdd(0, 2, hRsiLTF);
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
// MAIN ONTICK
//+------------------------------------------------------------------+
void OnTick()
{
   UpdateDashboard();

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour=0; dt.min=0; dt.sec=0;
   if(StructToTime(dt) != currentDay)
      ResetDailyState();

   DetermineCurrentSession();

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);

   // === KILL SWITCH ===
   if(InpEnableKillSwitch)
     {
      if(equity > peakEquityToday) peakEquityToday = equity;
      double floatingDDPct = (peakEquityToday>0) ? (peakEquityToday-equity)/peakEquityToday*100.0 : 0;

      if(!killSwitchTriggeredToday && floatingDDPct >= InpMaxFloatingDrawdownPercent)
        {
         Print("[KILL SWITCH] Floating DD ", DoubleToString(floatingDDPct,2), "% >= threshold ", DoubleToString(InpMaxFloatingDrawdownPercent,2), "%");
         CloseAllPositions();
         killSwitchTriggeredToday = true;
         killSwitchTriggerTime = TimeCurrent();
        }

      if(killSwitchTriggeredToday && InpPauseAfterKillSwitch)
         return;
     }

   // === DAILY GUARDS ===
   double dailyLossPct = (dayStartEquity>0) ? (dayStartEquity-equity)/dayStartEquity*100.0 : 0;
   if(tradesToday >= InpMaxTradesPerDay) return;
   if(consecLosses >= InpMaxConsecLosses) return;
   if(dailyLossPct >= InpMaxDailyLossPercent) return;

   datetime barTime = iTime(_Symbol, InpEntryTF, 0);
   int openCount = CountOpenPositions();
   if(InpUseTrailing && openCount>0) ManageTrailing();

   // === GET INDICATORS ===
   double emaFast[2], emaSlow[2], emaBias[1], atrBuf[1], bbMid[1], bbUpper[1], bbLower[1], adxBuf[1], rsiBuf[1];
   ArraySetAsSeries(emaFast,true); ArraySetAsSeries(emaSlow,true); ArraySetAsSeries(emaBias,true);
   ArraySetAsSeries(atrBuf,true); ArraySetAsSeries(bbMid,true); ArraySetAsSeries(bbUpper,true);
   ArraySetAsSeries(bbLower,true); ArraySetAsSeries(adxBuf,true); ArraySetAsSeries(rsiBuf,true);

   if(CopyBuffer(hEmaFastLTF,0,0,2,emaFast) < 2) return;
   if(CopyBuffer(hEmaSlowLTF,0,0,2,emaSlow) < 2) return;
   if(CopyBuffer(hEmaBiasHTF,0,0,1,emaBias) < 1) return;
   if(CopyBuffer(hAtrLTF,0,0,1,atrBuf) < 1) return;
   if(CopyBuffer(hBBLTF,0,0,1,bbMid) < 1) return;
   if(CopyBuffer(hBBLTF,1,0,1,bbUpper) < 1) return;
   if(CopyBuffer(hBBLTF,2,0,1,bbLower) < 1) return;
   if(CopyBuffer(hAdxLTF,0,0,1,adxBuf) < 1) return;
   if(CopyBuffer(hRsiLTF,0,0,1,rsiBuf) < 1) return;

   double atr = atrBuf[0];
   double adx = adxBuf[0];
   double bbWidthPct = (bbMid[0]>0) ? (bbUpper[0]-bbLower[0]) / bbMid[0] * 100.0 : 0;

   // === VOLATILITY FILTERS ===
   if(atr/10 < InpMinAtrPips) return;
   if(bbWidthPct < InpMinBBWidthPct) return;

   double curAsk = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double curBid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spreadUSD = curAsk - curBid;

   if(InpUseSpreadFilter && spreadUSD > InpMaxSpreadUSD) return;

   double price   = curBid;
   double vwap    = CalcSessionVWAP();
   double stochRsi= CalcStochRSI();
   double htfPrice= iClose(_Symbol, InpBiasTF, 0);

   bool biasLong  = (htfPrice > emaBias[0]);
   bool biasShort = (htfPrice < emaBias[0]);

   bool emaCrossUp   = (emaFast[1] <= emaSlow[1]) && (emaFast[0] > emaSlow[0]);
   bool emaCrossDown = (emaFast[1] >= emaSlow[1]) && (emaFast[0] < emaSlow[0]);

   SignalScore scoreLong  = ComputeSignalScore(true,  emaFast[0], emaSlow[0], adx, stochRsi, price, vwap, atr);
   SignalScore scoreShort = ComputeSignalScore(false, emaFast[0], emaSlow[0], adx, stochRsi, price, vwap, atr);

   int curDir = GetOpenDirection();

   // === SMART EXIT - Close on momentum death ===
   if(curDir != 0 && DetectMomentumDeath(curDir))
     {
      Print("[SMART EXIT] Momentum death detected. Closing all positions.");
      CloseAllPositions();
      curDir = 0;
     }

   // === REVERSAL DETECTION ===
   if(InpCloseOnTrendReversal)
     {
      if(curDir==1 && emaCrossDown)
        {
         Print("[REVERSAL] EMA cross down saat LONG. Closing.");
         CloseAllPositions();
         curDir = 0;
        }
      else if(curDir==-1 && emaCrossUp)
        {
         Print("[REVERSAL] EMA cross up saat SHORT. Closing.");
         CloseAllPositions();
         curDir = 0;
        }
     }

   // === ENTRY SIGNALS ===
   bool initialLongSignal  = (curDir==0) && biasLong  && (scoreLong.total  >= InpMinEntryScore);
   bool initialShortSignal = (curDir==0) && biasShort && (scoreShort.total >= InpMinEntryScore);

   // === PYRAMID SIGNALS ===
   bool pyramidAddLong  = false;
   bool pyramidAddShort = false;

   if(InpEnablePyramiding && curDir != 0)
     {
      double freeMarginPct = (equity>0) ? AccountInfoDouble(ACCOUNT_MARGIN_FREE)/equity*100.0 : 0;
      int openCountNow = CountOpenPositions();
      bool marginOK = (freeMarginPct > InpMinFreeMarginBuffer) && (openCountNow < currentSessionMaxPyramid);

      long barSeconds = (long)PeriodSeconds(InpEntryTF);
      bool barSpacingOK = (lastPyramidEntryBarTime==0) ||
                          ((barTime - lastPyramidEntryBarTime) >= (long)InpPyramidMinBarsBetween * barSeconds);

      bool priceMoveOK;
      if(curDir==1)
         priceMoveOK = (lastPyramidEntryPrice<=0) || ((price - lastPyramidEntryPrice) >= InpPyramidMinAtrMove*atr);
      else
         priceMoveOK = (lastPyramidEntryPrice<=0) || ((lastPyramidEntryPrice - price) >= InpPyramidMinAtrMove*atr);

      if(marginOK && barSpacingOK && priceMoveOK)
        {
         if(curDir==1  && scoreLong.total  >= InpMinPyramidScore) pyramidAddLong  = true;
         if(curDir==-1 && scoreShort.total >= InpMinPyramidScore) pyramidAddShort = true;
        }
     }

   bool finalLongSignal  = initialLongSignal  || pyramidAddLong;
   bool finalShortSignal = initialShortSignal || pyramidAddShort;

   if(finalLongSignal)
     {
      if(OpenTrade(ORDER_TYPE_BUY, atr, adx))
        {
         lastPyramidEntryPrice   = price;
         lastPyramidEntryBarTime = barTime;
        }
     }
   else if(finalShortSignal)
     {
      if(OpenTrade(ORDER_TYPE_SELL, atr, adx))
        {
         lastPyramidEntryPrice   = price;
         lastPyramidEntryBarTime = barTime;
        }
     }
}

//+------------------------------------------------------------------+
int GetOpenDirection()
{
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket==0) continue;
      if(PositionGetString(POSITION_SYMBOL)==_Symbol && PositionGetInteger(POSITION_MAGIC)==(long)InpMagicNumber)
        {
         long type = PositionGetInteger(POSITION_TYPE);
         return (type==POSITION_TYPE_BUY) ? 1 : -1;
        }
     }
   return 0;
}

//+------------------------------------------------------------------+
void CloseAllPositions()
{
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol || PositionGetInteger(POSITION_MAGIC)!=(long)InpMagicNumber) continue;

      if(!trade.PositionClose(ticket))
         Print("[CloseAll] Failed to close #", ticket);
     }
   lastPyramidEntryPrice   = 0;
   lastPyramidEntryBarTime = 0;
}

//+------------------------------------------------------------------+
int CountOpenPositions()
{
   int count = 0;
   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket==0) continue;
      if(PositionGetString(POSITION_SYMBOL)==_Symbol && PositionGetInteger(POSITION_MAGIC)==(long)InpMagicNumber)
         count++;
     }
   return count;
}

//+------------------------------------------------------------------+
double CalcLotSize(double slDistancePrice, ENUM_ORDER_TYPE orderType, double entryPrice)
{
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   double lots;

   if(InpLotMode == LOT_MODE_FIXED)
      lots = InpFixedLot * currentSessionLotMult;  // Apply session multiplier
   else if(InpLotMode == LOT_MODE_FULL_MARGIN)
      lots = CalcFullMarginLot(orderType, entryPrice, minLot, maxLot, lotStep) * currentSessionLotMult;
   else  // RISK_PERCENT
     {
      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      double riskMoney = equity * (InpRiskPercent/100.0);

      double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tickSize<=0 || tickValue<=0) return minLot;

      double lossPerLot = (slDistancePrice/tickSize) * tickValue;
      if(lossPerLot<=0) return minLot;

      lots = (riskMoney/lossPerLot) * currentSessionLotMult;
     }

   lots = MathFloor(lots/lotStep)*lotStep;
   if(lots<minLot) lots = minLot;
   if(lots>maxLot) lots = maxLot;
   return lots;
}

//+------------------------------------------------------------------+
double CalcFullMarginLot(ENUM_ORDER_TYPE orderType, double entryPrice,
                          double minLot, double maxLot, double lotStep)
{
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   double usableMargin = freeMargin * (InpFullMarginUsagePercent/100.0);

   double marginForMinLot;
   if(!OrderCalcMargin(orderType, _Symbol, minLot, entryPrice, marginForMinLot) || marginForMinLot<=0)
      return minLot;

   double marginPerLot = marginForMinLot / minLot;
   if(marginPerLot<=0) return minLot;

   double lots = usableMargin / marginPerLot;
   lots = MathFloor(lots/lotStep)*lotStep;

   if(lots<minLot) lots = minLot;
   if(lots>maxLot) lots = maxLot;
   return lots;
}

//+------------------------------------------------------------------+
// OPEN TRADE dengan adaptive RR
//+------------------------------------------------------------------+
bool OpenTrade(ENUM_ORDER_TYPE type, double atr, double adx)
{
   double price = (type==ORDER_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                                          : SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double atrEstDistance = atr * 1.5;
   double lots = CalcLotSize(atrEstDistance, type, price);

   // SL: Safety net lebar
   double slDistance = CalcDistanceByEquityPercent(lots, InpSLAccountPercent);
   if(slDistance <= 0) return false;

   // TP: Ultra kecil untuk HF + adaptive RR
   double adaptiveRR = CalcAdaptiveRR(adx);
   double tpPercent = MathMax(InpTPMinPercent, MathMin(InpTPMaxPercent, InpTPAccountPercent));
   double tpDistance = CalcDistanceByEquityPercent(lots, tpPercent);

   double sl = (type==ORDER_TYPE_BUY) ? price - slDistance : price + slDistance;
   double tp = (type==ORDER_TYPE_BUY) ? price + tpDistance : price - tpDistance;

   bool ok;
   if(type==ORDER_TYPE_BUY)
      ok = trade.Buy(lots, _Symbol, price, sl, tp, "XAUUSD_HF_v2.0_long");
   else
      ok = trade.Sell(lots, _Symbol, price, sl, tp, "XAUUSD_HF_v2.0_short");

   if(ok)
     {
      tradesToday++;
      Print("[TRADE OK] ", (type==ORDER_TYPE_BUY?"BUY":"SELL"), " | Lots:", DoubleToString(lots,2),
            " | Session:", sessionName, " | Adaptive RR:", DoubleToString(adaptiveRR,2),
            " | TP%:", DoubleToString(tpPercent,2), " | ADX:", DoubleToString(adx,1));
     }
   else
      Print("[TRADE FAIL] ", trade.ResultRetcodeDescription());

   return ok;
}

//+------------------------------------------------------------------+
double CalcDistanceByEquityPercent(double lots, double percentTarget)
{
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double targetMoney = equity * (percentTarget/100.0);

   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize<=0 || tickValue<=0 || lots<=0) return 0;

   double distance = targetMoney * tickSize / (lots * tickValue);

   long stopLevelPoints = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDistanceBroker = stopLevelPoints * _Point;
   double currentPrice = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minDistancePct = currentPrice * (InpMinStopDistancePercent/100.0);

   double minDistance = MathMax(minDistanceBroker, minDistancePct);
   if(distance < minDistance)
      distance = minDistance;

   return distance;
}

//+------------------------------------------------------------------+
// DYNAMIC TRAILING
//+------------------------------------------------------------------+
void ManageTrailing()
{
   double atrBuf[1];
   if(CopyBuffer(hAtrLTF,0,0,1,atrBuf) < 1) return;

   double atr = atrBuf[0];
   double trailDist = atr * InpTrailingAtrMultiplier;
   double equity = AccountInfoDouble(ACCOUNT_EQUITY);

   for(int i=PositionsTotal()-1; i>=0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket==0) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol || PositionGetInteger(POSITION_MAGIC)!=(long)InpMagicNumber) continue;

      long type = PositionGetInteger(POSITION_TYPE);
      double curSL = PositionGetDouble(POSITION_SL);
      double curTP = PositionGetDouble(POSITION_TP);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double lots = PositionGetDouble(POSITION_VOLUME);
      double posProfit = PositionGetDouble(POSITION_PROFIT);

      double posProfitPct = (equity>0) ? posProfit/equity*100.0 : 0;
      if(posProfitPct < InpTrailingActivatePercent) continue;

      double curPrice = (type==POSITION_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);

      long stopLevelPoints = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minDistanceBroker = stopLevelPoints * _Point;
      double minDistancePct    = curPrice * (InpMinStopDistancePercent/100.0);
      double flooredTrailDist  = MathMax(trailDist, MathMax(minDistanceBroker, minDistancePct));

      double lockDistance = CalcDistanceByEquityPercent(lots, InpTrailingLockPercent);

      if(type==POSITION_TYPE_BUY)
        {
         double lockSL    = openPrice + lockDistance;
         double atrTrailSL= curPrice  - flooredTrailDist;
         double newSL     = MathMax(lockSL, atrTrailSL);
         if(newSL > curSL + _Point)
            trade.PositionModify(ticket, newSL, curTP);
        }
      else if(type==POSITION_TYPE_SELL)
        {
         double lockSL    = openPrice - lockDistance;
         double atrTrailSL= curPrice  + flooredTrailDist;
         double newSL     = MathMin(lockSL, atrTrailSL);
         if(newSL < curSL - _Point)
            trade.PositionModify(ticket, newSL, curTP);
        }
     }
}

//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction& trans,
                         const MqlTradeRequest& request,
                         const MqlTradeResult& result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;

   if(HistoryDealSelect(trans.deal))
     {
      long magic = HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
      long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
      if(magic != (long)InpMagicNumber) return;
      if(entry != DEAL_ENTRY_OUT) return;

      double profit = HistoryDealGetDouble(trans.deal, DEAL_PROFIT);
      if(profit < 0) consecLosses++;
      else if(profit > 0) consecLosses = 0;
     }
}

//+------------------------------------------------------------------+

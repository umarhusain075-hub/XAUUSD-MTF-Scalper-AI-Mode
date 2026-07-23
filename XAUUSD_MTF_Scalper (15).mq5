//+------------------------------------------------------------------+
//|                                       XAUUSD_MTF_Scalper.mq5      |
//|  EA scalping XAUUSD multi-timeframe: VWAP + EMA + StochRSI + ADX |
//|  Bias di HTF, entry di LTF, filter volatilitas+spread, risk mgmt  |
//|  v1.33 - Proteksi profit lock utk cegah equity giveback besar    |
//|  Perubahan v1.33:                                                |
//|   - Tambah Global Equity Profit Lock: kunci profit setelah akun   |
//|     naik, tutup semua posisi jika giveback dari peak terlalu besar|
//|   - Default risiko diturunkan agar profit besar tidak balik habis.|
//|  Perubahan v1.32:                                                |
//|   - Default dibuat MASIF: cap 600 trade/hari, pyramid 80 posisi,|
//|     max 2 entry/candle M1 (lebih aman dari v1.32 awal).           |
//|   - Risk per trade diperkecil, TP cepat, trailing aktif, daily DD |
//|     dan kill switch diperketat agar agresif tapi tetap ada rem.   |
//|  Perubahan vs v1.20:                                              |
//|   1) Entry awal TIDAK LAGI wajib pas momen EMA cross (yg jarang   |
//|      terjadi) - cukup "tren sedang selaras" (bias+EMA+ADX). Ini   |
//|      penyebab utama sedikitnya entry di backtest 1.10-1.20.       |
//|   2) Band VWAP dilonggarkan 0.1% -> 0.5%.                         |
//|   3) ADX threshold diturunkan (entry 20->12, hold 18->8).         |
//|   4) Filter ATR min & lebar BB min dilonggarkan (lebih byk lolos).|
//|   5) Pyramiding: jarak antar-add 3->1 bar, min gerak 0.5->0.2 ATR,|
//|      cap posisi 10->20.                                           |
//|   6) InpMaxTradesPerDay 15->60 (jgn jadi hard cap yg tak disadari)|
//|  CATATAN: frekuensi naik = risiko overtrading & sinyal lemah naik.|
//|  Semua angka ini input, tuning ulang jika win rate turun drastis. |
//|  Perubahan v1.10->v1.20 (masih berlaku di versi ini):              |
//|   - Period EMA/RSI/StochRSI/ATR diturunkan -> lebih responsif     |
//|   - Pyramiding trend-following (bukan re-cross) + ADX hysteresis  |
//|   - Auto-close semua posisi saat reversal EMA terkonfirmasi       |
//+------------------------------------------------------------------+
#property copyright "Educational template"
#property version   "1.33"
#property strict
#include <Trade\Trade.mqh>
CTrade trade;

//------------------------------------------------------------------
// INPUTS
//------------------------------------------------------------------
input group "=== Timeframe ==="
input ENUM_TIMEFRAMES InpBiasTF        = PERIOD_M15;   // Timeframe untuk filter bias (HTF)
input ENUM_TIMEFRAMES InpEntryTF       = PERIOD_M1;    // Timeframe untuk entry trigger (LTF)

input group "=== Tampilan (Dashboard & Indikator di Chart) ==="
input bool   InpShowDashboard          = true;            // Tampilkan panel dashboard sinyal di chart
input bool   InpShowIndicatorsOnChart  = true;             // Plot EMA/BB/VWAP di chart utama + ADX/RSI di subwindow
input int    InpDashboardXOffset       = 12;               // Jarak dashboard dari tepi kiri chart (px)
input int    InpDashboardYOffset       = 20;               // Jarak dashboard dari tepi atas chart (px)

input group "=== Indikator (period diturunkan agar lebih sensitif thd tren) ==="
input int    InpEmaFast                = 3;             // EMA cepat (LTF) - sebelumnya 9
input int    InpEmaSlow                = 8;             // EMA lambat (LTF) - sebelumnya 21
input int    InpEmaBiasPeriod          = 21;            // EMA filter tren (HTF) - sebelumnya 50
input int    InpRsiPeriod              = 5;             // Period RSI dasar utk StochRSI - sebelumnya 9
input int    InpStochLen               = 5;             // Lookback Stochastic-of-RSI - sebelumnya 9
input int    InpStochOversold          = 20;            // Batas oversold
input int    InpStochOverbought        = 80;            // Batas overbought

input group "=== Filter volatilitas ==="
input int    InpAtrPeriod              = 7;             // Period ATR - sebelumnya 14, sedikit lebih responsif
input double InpMinAtrPips             = 5.0;           // ATR minimum (poin) - diturunkan dari 30 agar lebih banyak bar lolos filter volatilitas
input int    InpBBPeriod               = 20;            // Period Bollinger Band
input double InpBBDeviation            = 2.0;           // Deviasi BB
input double InpMinBBWidthPct          = 0.01;          // Lebar BB minimum (%) - diturunkan dari 0.08, filter sideways lebih longgar

input group "=== Filter spread & sesi (khusus Gold) ==="
input bool   InpUseSpreadFilter        = true;           // Aktifkan filter spread
input double InpMaxSpreadUSD           = 0.80;           // Spread maksimum dalam USD
input bool   InpLogSpreadDebug         = false;          // Cetak spread aktual ke Journal
input bool   InpUseSessionFilter       = false;          // Aktifkan filter jam trading
input int    InpSessionStartHour       = 8;              // Jam mulai trading (waktu server broker)
input int    InpSessionEndHour         = 21;             // Jam akhir trading (waktu server broker)

enum ENUM_LOT_MODE
  {
   LOT_MODE_FIXED = 0,        // Lot tetap (manual)
   LOT_MODE_RISK_PERCENT = 1, // Dihitung otomatis dari % risk modal
   LOT_MODE_FULL_MARGIN = 2   // Pakai margin tersedia semaksimal mungkin
  };

input group "=== Position sizing ==="
input ENUM_LOT_MODE InpLotMode         = LOT_MODE_RISK_PERCENT; // Mode penentuan lot
input double InpFixedLot               = 0.01;           // Lot tetap (jika mode = Fixed)
input double InpFullMarginUsagePercent = 15.0;           // % free margin yang dipakai (mode Full margin)
input int    InpMaxConcurrentPositions = 1;              // Maksimal posisi bersamaan (jika pyramiding OFF)

input group "=== Scaling / Pyramiding (trend-following, sudah diperbaiki) ==="
input bool   InpEnablePyramiding       = true;           // Terus nambah posisi searah tren selama tren masih valid
input double InpMinFreeMarginBuffer    = 50.0;           // Berhenti nambah jika free margin < X% dari equity
input int    InpMaxPyramidPositions    = 80;            // Hard cap jumlah posisi saat pyramiding - diturunkan agar DD lebih terkendali
input int    InpPyramidMinBarsBetween  = 0;              // Jarak minimum (dlm bar LTF) antar penambahan posisi - diturunkan dari 3 agar lebih sering nambah
input double InpPyramidMinAtrMove      = 0.03;            // Harga hrs bergerak min X * ATR searah tren sejak entry terakhir - agresif utk target 250-1000 entry/hari
input int    InpMaxEntriesPerBar       = 2;              // Rem mikro: maksimum entry per candle LTF agar tidak spam order tanpa batas saat tick ramai

input group "=== Kekuatan Tren (ADX) - deteksi tren menguat/melemah ==="
input int    InpAdxPeriod              = 7;              // Period ADX (diturunkan agar responsif)
input double InpAdxMinForEntry         = 8.0;            // (Legacy/referensi) - skala atas ADX utk skor sekarang pakai InpAdxSuperStrong
input double InpAdxWeakenLevel         = 8.0;            // Ambang longgar utk hold pyramid
input double InpAdxScoreFloor          = 5.0;             // ADX di bawah ini kontribusi skor ADX = 0 (dianggap tanpa arah)
input double InpAdxSuperStrong         = 24.0;           // Skala ATAS skor ADX - ADX >= ini dpt skor ADX PENUH (25/25)

input group "=== Smart Decision Engine (skor 0-100, ganti AND keras) ==="
input double InpMinEntryScore          = 42.0;            // Skor minimum utk ENTRY AWAL (skala 0-100). EMA 25 + ADX 25 + StochRSI 30 + VWAP 20
input double InpMinPyramidScore        = 35.0;            // Skor minimum utk ENTRY TAMBAHAN/pyramid - lbh rendah krn tren sdh tervalidasi oleh posisi berjalan

input group "=== Debug ==="
input bool   InpEnableDebugLog           = true;         // Cetak ke Journal alasan kenapa entry TIDAK terjadi tiap bar (utk diagnosa)
input bool   InpCloseOnTrendReversal   = true;           // Tutup semua posisi otomatis jika EMA fast cross balik arah (reversal terkonfirmasi)

input group "=== Stop Loss (jaring pengaman lebar - rem utama ada di Kill Switch) ==="
input double InpSLAccountPercent       = 1.2;            // SL tiap posisi = rugi maksimal X% equity; diperkecil utk mode masif agar risiko per-leg tetap ringan
input double InpSLShrinkPerLeg         = 0.0;             // Tidak lagi shrink per-leg - disederhanakan, SL flat semua leg
input double InpSLMinPercent           = 0.6;             // Batas minimum SL dinamis per-leg jika InpSLShrinkPerLeg diaktifkan ulang
input double InpMinStopDistancePercent = 0.02;            // Jarak SL/TP minimum sbg % dari harga - floor teknis broker

input group "=== Take Profit ==="
input bool   InpUseAccountPercentTP    = true;           // true = TP berbasis % modal (target 1-2% per posisi); false = TP dari RR ratio
input double InpTPAccountPercent       = 0.18;            // Target profit kecil per entry agar rotasi posisi cepat utk mode 250-1000 entry/hari

input group "=== Kill Switch (proteksi floating drawdown realtime) ==="
input bool   InpEnableKillSwitch       = true;           // Aktifkan proteksi floating drawdown realtime
input double InpMaxFloatingDrawdownPercent = 2.5;        // REM UTAMA: tutup paksa semua posisi jika floating DD agregat >= X% dari peak equity harian
input bool   InpPauseAfterKillSwitch   = true;            // Berhenti entry baru sisa hari itu setelah kill switch aktif

input group "=== Global Profit Lock (anti profit balik habis) ==="
input bool   InpEnableGlobalProfitLock = true;            // Kunci profit total sejak EA start agar equity peak tidak dikembalikan ke market
input double InpProfitLockStartPercent = 25.0;            // Profit lock aktif setelah equity naik >= X% dari equity awal EA
input double InpMaxGivebackFromPeakPercent = 12.0;        // Jika sudah aktif, close all saat equity turun X% dari peak tertinggi
input bool   InpPauseAfterProfitLock   = true;            // Setelah profit lock trigger, pause entry baru sampai EA di-restart/manual reset

input group "=== Risk management ==="
input double InpRiskPercent            = 0.015;           // Risk per trade (% equity), jika mode = Risk %
input double InpRiskRewardRatio        = 0.75;           // Target TP = SL_distance * RR jika TP berbasis % akun dimatikan
input bool   InpUseTrailing            = true;           // Trailing aktif sebagai pengunci profit cepat utk mode entry masif
input double InpTrailingAtrMultiplier  = 1.0;             // Jarak trailing SETELAH aktif = ATR * multiplier (dinaikkan lg dari 0.75 krn skrg sudah ada floor+activation gate)
input double InpTrailingActivatePercent = 0.10;          // Trailing BARU MULAI aktif setelah floating profit posisi >= X% equity - diturunkan dari 1.0 krn target TP skrg cuma 1.2%
input double InpTrailingLockPercent     = 0.03;          // Begitu aktif, SL langsung dikunci minimal sejauh X% equity profit ("dikit di atas BEP") - diturunkan dari 0.5
input int    InpMaxTradesPerDay        = 600;           // Batas jumlah entry per hari - tetap masif, tapi diturunkan utk mengurangi DD
input int    InpMaxConsecLosses        = 12;             // Stop EA setelah N loss beruntun (hari itu)
input double InpMaxDailyLossPercent    = 1.2;            // Stop EA jika rugi harian > X% equity
input ulong  InpMagicNumber            = 990211;         // Magic number


//------------------------------------------------------------------
// FORWARD DECLARATIONS (helper baru dipanggil sebelum definisi fisiknya)
//------------------------------------------------------------------
bool CanOpenMoreThisBar(datetime barTime);
void RegisterEntryForBar(datetime barTime);
bool CheckGlobalProfitLock(double equity);
double NormalizeLotVolume(double lots);
double CalcFullMarginLot(ENUM_ORDER_TYPE orderType, double entryPrice,
                         double minLot, double maxLot, double lotStep);

//------------------------------------------------------------------
// HANDLES & STATE
//------------------------------------------------------------------
int hEmaFastLTF, hEmaSlowLTF, hEmaBiasHTF, hRsiLTF, hAtrLTF, hBBLTF, hAdxLTF;

datetime lastEntryBarTime        = 0;
int      tradesToday             = 0;
int      consecLosses            = 0;
double   dayStartEquity          = 0;
datetime currentDay              = 0;
double   peakEquityToday         = 0;
double   initialEquityAtStart     = 0;
double   peakEquityAllTime        = 0;
bool     killSwitchTriggeredToday = false;
bool     profitLockTriggered      = false;

// state khusus utk pyramiding trend-following
double   lastPyramidEntryPrice   = 0;
datetime lastPyramidEntryBarTime = 0;
datetime lastDebugLogBarTime     = 0; // throttle debug log: max 1x print per bar, bukan tiap tick
datetime currentEntryLimitBarTime = 0; // candle LTF aktif untuk penghitung entry mikro
int      entriesThisBar          = 0; // jumlah entry pada candle LTF aktif
double   cachedVwapValue         = 0; // cache VWAP supaya hitungan historis tidak diulang tiap tick
datetime cachedVwapBarTime       = 0; // bar aktif yg dipakai utk cache VWAP

//------------------------------------------------------------------
// DASHBOARD & CHART OBJECTS
//------------------------------------------------------------------
#define DASH_PREFIX "XAUEA_"

double   prevVwapValue   = 0;
datetime prevVwapBarTime = 0;

//+------------------------------------------------------------------+
int OnInit()
  {
   hEmaFastLTF = iMA(_Symbol, InpEntryTF, InpEmaFast, 0, MODE_EMA, PRICE_CLOSE);
   hEmaSlowLTF = iMA(_Symbol, InpEntryTF, InpEmaSlow, 0, MODE_EMA, PRICE_CLOSE);
   hEmaBiasHTF = iMA(_Symbol, InpBiasTF,  InpEmaBiasPeriod, 0, MODE_EMA, PRICE_CLOSE);
   hRsiLTF     = iRSI(_Symbol, InpEntryTF, InpRsiPeriod, PRICE_CLOSE);
   hAtrLTF     = iATR(_Symbol, InpEntryTF, InpAtrPeriod);
   hBBLTF      = iBands(_Symbol, InpEntryTF, InpBBPeriod, 0, InpBBDeviation, PRICE_CLOSE);
   hAdxLTF     = iADX(_Symbol, InpEntryTF, InpAdxPeriod);

   if(hEmaFastLTF==INVALID_HANDLE || hEmaSlowLTF==INVALID_HANDLE || hEmaBiasHTF==INVALID_HANDLE ||
      hRsiLTF==INVALID_HANDLE || hAtrLTF==INVALID_HANDLE || hBBLTF==INVALID_HANDLE || hAdxLTF==INVALID_HANDLE)
     {
      Print("Gagal membuat handle indikator");
      return(INIT_FAILED);
     }

   trade.SetExpertMagicNumber(InpMagicNumber);
   initialEquityAtStart = AccountInfoDouble(ACCOUNT_EQUITY);
   peakEquityAllTime    = initialEquityAtStart;
   profitLockTriggered  = false;
   ResetDailyState();

   if(InpShowIndicatorsOnChart)
      AttachIndicatorsToChart();

   if(InpShowDashboard)
      CreateDashboard();

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
// Pasang indikator yg dipakai EA langsung ke chart supaya terlihat visual:
// - EMA fast/slow (LTF) & EMA bias (HTF) & Bollinger Bands -> chart utama
// - ADX -> subwindow terpisah
// - RSI dasar (basis StochRSI) -> subwindow terpisah (StochRSI sendiri custom,
//   dihitung manual di EA, jadi tidak bisa di-attach sbg indikator native;
//   nilainya tetap ditampilkan di panel dashboard).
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

   // VWAP sesi baru dimulai -> hapus garis VWAP hari sebelumnya dari chart
   ObjectsDeleteAll(0, DASH_PREFIX+"VWAP_");
   prevVwapValue   = 0;
   prevVwapBarTime = 0;
   cachedVwapValue = 0;
   cachedVwapBarTime = 0;
   currentEntryLimitBarTime = 0;
   entriesThisBar = 0;
  }

//+------------------------------------------------------------------+
double CalcSessionVWAP()
  {
   datetime activeBarTime = iTime(_Symbol, InpEntryTF, 0);
   if(cachedVwapBarTime == activeBarTime && cachedVwapValue > 0)
      return cachedVwapValue;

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
   if(sumV <= 0)
     {
      cachedVwapValue = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      cachedVwapBarTime = activeBarTime;
      return cachedVwapValue;
     }

   cachedVwapValue = sumPV/sumV;
   cachedVwapBarTime = activeBarTime;
   return cachedVwapValue;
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
// SMART DECISION ENGINE
// Ganti logic "AND keras" (semua syarat harus true) dgn skor gabungan
// 0-100. Tiap komponen kontribusi bertahap (bukan lolos/blokir total),
// jadi satu indikator ekstrem tidak lagi bisa memveto sinyal sendirian
// kalau komponen lain kuat - ini yg dulu diakali manual via "super-trend
// override". Sekarang tidak perlu hack itu lagi, tergantikan natural.
//+------------------------------------------------------------------+
struct SignalScore
  {
   double total;
   double emaScore;   // 0-25 : keselarasan arah + kekuatan pemisahan EMA relatif ATR
   double adxScore;    // 0-25 : kekuatan tren, linear dari floor sampai "super strong"
   double stochScore;  // 0-30 : posisi StochRSI, trapezoid (bukan hard cutoff)
   double vwapScore;   // 0-20 : posisi harga relatif VWAP
  };

SignalScore ComputeSignalScore(bool forLong, double emaFast, double emaSlow, double adx,
                                double stochRsi, double price, double vwap, double atr)
  {
   SignalScore s;
   s.emaScore=0; s.adxScore=0; s.stochScore=0; s.vwapScore=0;

   // --- EMA (0-25): harus searah dulu, baru kekuatan pemisahan (dlm satuan ATR) menentukan skornya ---
   bool emaAligned = forLong ? (emaFast > emaSlow) : (emaFast < emaSlow);
   if(emaAligned && atr > 0)
     {
      double sepInAtr = MathAbs(emaFast-emaSlow) / atr;
      s.emaScore = MathMin(25.0, sepInAtr * 25.0); // pemisahan >= 1x ATR = skor penuh
     }

   // --- ADX (0-25): linear dari InpAdxScoreFloor (skor 0) sampai InpAdxSuperStrong (skor 25) ---
   double adxRange = InpAdxSuperStrong - InpAdxScoreFloor;
   if(adx > InpAdxScoreFloor && adxRange > 0)
      s.adxScore = 25.0 * MathMin(1.0, (adx-InpAdxScoreFloor)/adxRange);
   else if(adx > InpAdxScoreFloor)
      s.adxScore = 25.0;

   // --- StochRSI (0-30): trapezoid, zona ideal beda utk long/short, tetap ada skor kecil di ekstrem ---
   double loZero, loFull, hiFull, hiZero;
   if(forLong) { loZero=5;  loFull=30; hiFull=55; hiZero=85; }
   else        { loZero=15; loFull=45; hiFull=70; hiZero=95; }

   if(stochRsi >= loFull && stochRsi <= hiFull)
      s.stochScore = 30.0;
   else if(stochRsi > loZero && stochRsi < loFull)
      s.stochScore = 30.0 * (stochRsi-loZero)/(loFull-loZero);
   else if(stochRsi > hiFull && stochRsi < hiZero)
      s.stochScore = 30.0 * (hiZero-stochRsi)/(hiZero-hiFull);
   else
      s.stochScore = 0;

   // --- VWAP (0-20): searah penuh kalau di sisi yg benar, taper turun ke 0 di jarak 0.5% berlawanan ---
   double vwapDistPct = (vwap>0) ? (price-vwap)/vwap*100.0 : 0; // positif = harga di atas VWAP
   if(forLong)
      s.vwapScore = (vwapDistPct>=0) ? 20.0 : MathMax(0.0, 20.0*(1.0+vwapDistPct/0.5));
   else
      s.vwapScore = (vwapDistPct<=0) ? 20.0 : MathMax(0.0, 20.0*(1.0-vwapDistPct/0.5));

   s.total = s.emaScore + s.adxScore + s.stochScore + s.vwapScore;
   return s;
  }

//+------------------------------------------------------------------+
// Tambah/perpanjang garis VWAP di chart. Dipanggil sekali per bar baru
// (bukan tiap tick) supaya jumlah object tidak membengkak. VWAP reset
// tiap hari (lihat ObjectsDeleteAll di ResetDailyState).
//+------------------------------------------------------------------+
void UpdateVwapLine(double vwapValue, datetime barTime)
  {
   if(!InpShowIndicatorsOnChart) return;

   if(prevVwapBarTime != 0 && barTime > prevVwapBarTime)
     {
      string segName = DASH_PREFIX + "VWAP_" + IntegerToString((long)barTime);
      if(ObjectFind(0, segName) < 0)
        {
         ObjectCreate(0, segName, OBJ_TREND, 0, prevVwapBarTime, prevVwapValue, barTime, vwapValue);
         ObjectSetInteger(0, segName, OBJPROP_COLOR, clrGold);
         ObjectSetInteger(0, segName, OBJPROP_WIDTH, 2);
         ObjectSetInteger(0, segName, OBJPROP_STYLE, STYLE_SOLID);
         ObjectSetInteger(0, segName, OBJPROP_RAY_RIGHT, false);
         ObjectSetInteger(0, segName, OBJPROP_RAY_LEFT, false);
         ObjectSetInteger(0, segName, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, segName, OBJPROP_HIDDEN, true);
        }
     }
   prevVwapValue   = vwapValue;
   prevVwapBarTime = barTime;
  }

//+------------------------------------------------------------------+
// Buat elemen dashboard (dipanggil sekali di OnInit). Sesudah ini,
// UpdateDashboard() tinggal update teks/warna, bukan create ulang.
//+------------------------------------------------------------------+
void CreateDashboard()
  {
   int panelWidth  = 340;
   int panelHeight = 290;

   string bg = DASH_PREFIX + "BG";
   ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, InpDashboardXOffset);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, InpDashboardYOffset);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, panelWidth);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, panelHeight);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'20,20,20');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_COLOR, clrDimGray);
   ObjectSetInteger(0, bg, OBJPROP_BACK, false);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);

   // baris-baris teks dibuat kosong dulu; isinya diisi di UpdateDashboard()
   string rows[] = {"TITLE","BIAS","EMA","ADX","STOCH","VWAP","VOL","SPREAD","POS","TRADES","KILL","SCORE","SIGNAL"};
   for(int i=0; i<ArraySize(rows); i++)
      SetDashLabel(DASH_PREFIX+rows[i], "", clrWhite, InpDashboardXOffset+10, InpDashboardYOffset+8+i*22, 9);
  }

//+------------------------------------------------------------------+
// Create-if-missing lalu set teks/warna sebuah baris label dashboard.
//+------------------------------------------------------------------+
void SetDashLabel(string name, string text, color clr, int xDist, int yDist, int fontSize)
  {
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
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
// Update seluruh panel dashboard. Dipanggil TIAP TICK (bukan cuma bar
// baru) supaya spread, floating DD, dan status posisi terasa live.
// Sengaja meng-copy buffer sendiri (independen dari OnTick logic
// perdagangan) supaya dashboard tetap jalan walau logic trading lagi
// early-return (mis. kena daily guard / kill switch pause).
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
   double pointsAtr = atr / _Point;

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

   int curDir = GetOpenDirection();
   int openCount = CountOpenPositions();

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   double floatingDDPct = (peakEquityToday>0) ? (peakEquityToday-equity)/peakEquityToday*100.0 : 0;

   // --- TITLE ---
   SetDashLabel(DASH_PREFIX+"TITLE", "XAUUSD MTF Scalper v1.33 LOCK", clrWhite, InpDashboardXOffset+10, InpDashboardYOffset+8, 10);

   // --- BIAS HTF ---
   string biasTxt = biasLong ? "LONG" : (biasShort ? "SHORT" : "NETRAL");
   color  biasClr = biasLong ? clrLimeGreen : (biasShort ? clrTomato : clrSilver);
   SetDashLabel(DASH_PREFIX+"BIAS", "Bias HTF   : " + biasTxt, biasClr, InpDashboardXOffset+10, InpDashboardYOffset+30, 9);

   // --- EMA ---
   string emaTxt = "EMA " + DoubleToString(InpEmaFast,0) + "/" + DoubleToString(InpEmaSlow,0) + "  : " +
                    (emaBullish ? "BULLISH" : "BEARISH");
   SetDashLabel(DASH_PREFIX+"EMA", emaTxt, emaBullish ? clrLimeGreen : clrTomato, InpDashboardXOffset+10, InpDashboardYOffset+52, 9);

   // --- ADX ---
   string adxStatus; color adxClr;
   if(adx >= InpAdxSuperStrong)          { adxStatus = "SANGAT KUAT"; adxClr = clrLimeGreen; }
   else if(adx >= InpAdxScoreFloor)      { adxStatus = "SEDANG";      adxClr = clrGold;       }
   else                                  { adxStatus = "LEMAH";       adxClr = clrTomato;     }
   SetDashLabel(DASH_PREFIX+"ADX", "ADX(" + IntegerToString(InpAdxPeriod) + ")   : " + DoubleToString(adx,1) + "  " + adxStatus,
                adxClr, InpDashboardXOffset+10, InpDashboardYOffset+74, 9);

   // --- StochRSI ---
   string stochZone = (stochRsi <= InpStochOversold) ? "OVERSOLD" : (stochRsi >= InpStochOverbought) ? "OVERBOUGHT" : "NETRAL";
   SetDashLabel(DASH_PREFIX+"STOCH", "StochRSI   : " + DoubleToString(stochRsi,1) + "  " + stochZone,
                clrSilver, InpDashboardXOffset+10, InpDashboardYOffset+96, 9);

   // --- VWAP ---
   string vwapPos = (price >= vwap) ? "diatas" : "dibawah";
   SetDashLabel(DASH_PREFIX+"VWAP", "VWAP       : " + DoubleToString(vwap,2) + "  (harga " + vwapPos + ")",
                clrSilver, InpDashboardXOffset+10, InpDashboardYOffset+118, 9);

   // --- Volatilitas ---
   bool volOK = (pointsAtr >= InpMinAtrPips) && (bbWidthPct >= InpMinBBWidthPct);
   SetDashLabel(DASH_PREFIX+"VOL", "ATR/BBw    : " + DoubleToString(pointsAtr,0) + "p / " + DoubleToString(bbWidthPct,3) + "%  " +
                (volOK ? "OK" : "RENDAH"), volOK ? clrLimeGreen : clrGold, InpDashboardXOffset+10, InpDashboardYOffset+140, 9);

   // --- Spread ---
   bool spreadOK = (!InpUseSpreadFilter) || (spreadUSD <= InpMaxSpreadUSD);
   SetDashLabel(DASH_PREFIX+"SPREAD", "Spread     : $" + DoubleToString(spreadUSD,2) + " / max $" + DoubleToString(InpMaxSpreadUSD,2),
                spreadOK ? clrSilver : clrTomato, InpDashboardXOffset+10, InpDashboardYOffset+162, 9);

   // --- Posisi terbuka ---
   string posTxt;
   if(curDir==0) posTxt = "Tidak ada posisi";
   else
     {
      double totalLots = 0;
      for(int i=PositionsTotal()-1; i>=0; i--)
        {
         ulong ticket = PositionGetTicket(i);
         if(ticket==0) continue;
         if(PositionGetString(POSITION_SYMBOL)==_Symbol && PositionGetInteger(POSITION_MAGIC)==(long)InpMagicNumber)
            totalLots += PositionGetDouble(POSITION_VOLUME);
        }
      posTxt = (curDir==1 ? "LONG" : "SHORT") + string(" x") + IntegerToString(openCount) + "  (" + DoubleToString(totalLots,2) + " lot)";
     }
   SetDashLabel(DASH_PREFIX+"POS", "Posisi     : " + posTxt, curDir==1 ? clrLimeGreen : (curDir==-1 ? clrTomato : clrSilver),
                InpDashboardXOffset+10, InpDashboardYOffset+184, 9);

   // --- Trade hari ini ---
   SetDashLabel(DASH_PREFIX+"TRADES", "Trade hari : " + IntegerToString(tradesToday) + "/" + IntegerToString(InpMaxTradesPerDay) +
                "   LossBeruntun: " + IntegerToString(consecLosses) + "/" + IntegerToString(InpMaxConsecLosses),
                clrSilver, InpDashboardXOffset+10, InpDashboardYOffset+206, 9);

   // --- Kill switch ---
   string killTxt = killSwitchTriggeredToday ? "KILL" : (profitLockTriggered ? "PROFIT LOCK" : "Standby");
   SetDashLabel(DASH_PREFIX+"KILL", "Risk Guard : " + killTxt + "   FloatDD: " + DoubleToString(floatingDDPct,2) + "%",
                (killSwitchTriggeredToday || profitLockTriggered) ? clrTomato : clrSilver, InpDashboardXOffset+10, InpDashboardYOffset+228, 9);

   // --- Entry Quality / Score (poin #1 & #5 Smart Decision Engine) ---
   double activeScore, activeThreshold; string activeLabel; SignalScore activeBreakdown;
   if(curDir==1)       { activeScore=scoreLong.total;  activeThreshold=InpMinPyramidScore; activeLabel="LONG(add)";  activeBreakdown=scoreLong;  }
   else if(curDir==-1) { activeScore=scoreShort.total; activeThreshold=InpMinPyramidScore; activeLabel="SHORT(add)"; activeBreakdown=scoreShort; }
   else if(biasLong)   { activeScore=scoreLong.total;  activeThreshold=InpMinEntryScore;   activeLabel="LONG";       activeBreakdown=scoreLong;  }
   else if(biasShort)  { activeScore=scoreShort.total; activeThreshold=InpMinEntryScore;   activeLabel="SHORT";      activeBreakdown=scoreShort; }
   else                { activeScore=0; activeThreshold=InpMinEntryScore; activeLabel="NETRAL"; activeBreakdown=scoreLong; }

   color scoreClr = (activeScore>=activeThreshold) ? clrLimeGreen : (activeScore>=activeThreshold*0.7 ? clrGold : clrTomato);
   SetDashLabel(DASH_PREFIX+"SCORE", "Entry Quality: " + DoubleToString(activeScore,0) + "% (" + activeLabel + ") [E" +
                DoubleToString(activeBreakdown.emaScore,0) + " A" + DoubleToString(activeBreakdown.adxScore,0) +
                " S" + DoubleToString(activeBreakdown.stochScore,0) + " V" + DoubleToString(activeBreakdown.vwapScore,0) + "]",
                scoreClr, InpDashboardXOffset+10, InpDashboardYOffset+250, 9);

   // --- Sinyal aktif saat ini ---
   string sigTxt; color sigClr = clrWhite;
   if(killSwitchTriggeredToday && InpPauseAfterKillSwitch)
     { sigTxt = "PAUSE (kill switch)"; sigClr = clrTomato; }
   else if(curDir==0 && biasLong && scoreLong.total>=InpMinEntryScore)
     { sigTxt = "SIAP ENTRY LONG"; sigClr = clrLimeGreen; }
   else if(curDir==0 && biasShort && scoreShort.total>=InpMinEntryScore)
     { sigTxt = "SIAP ENTRY SHORT"; sigClr = clrTomato; }
   else if(curDir==1 && scoreLong.total>=InpMinPyramidScore)
     { sigTxt = "TREN LONG BERLANJUT (siap add)"; sigClr = clrLimeGreen; }
   else if(curDir==-1 && scoreShort.total>=InpMinPyramidScore)
     { sigTxt = "TREN SHORT BERLANJUT (siap add)"; sigClr = clrTomato; }
   else if(curDir==1)
     { sigTxt = "LONG - skor blm cukup"; sigClr = clrGold; }
   else if(curDir==-1)
     { sigTxt = "SHORT - skor blm cukup"; sigClr = clrGold; }
   else
     { sigTxt = "STANDBY"; sigClr = clrSilver; }
   SetDashLabel(DASH_PREFIX+"SIGNAL", "SINYAL     : " + sigTxt, sigClr, InpDashboardXOffset+10, InpDashboardYOffset+272, 9);

   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
bool CheckGlobalProfitLock(double equity)
  {
   if(!InpEnableGlobalProfitLock) return false;

   if(initialEquityAtStart <= 0)
      initialEquityAtStart = equity;

   if(equity > peakEquityAllTime)
      peakEquityAllTime = equity;

   double profitFromStartPct = (initialEquityAtStart>0) ? (peakEquityAllTime-initialEquityAtStart)/initialEquityAtStart*100.0 : 0;
   double givebackPct = (peakEquityAllTime>0) ? (peakEquityAllTime-equity)/peakEquityAllTime*100.0 : 0;

   if(!profitLockTriggered && profitFromStartPct >= InpProfitLockStartPercent && givebackPct >= InpMaxGivebackFromPeakPercent)
     {
      Print("GLOBAL PROFIT LOCK AKTIF: equity peak ", DoubleToString(peakEquityAllTime,2),
            " turun/giveback ", DoubleToString(givebackPct,2),
            "% setelah profit ", DoubleToString(profitFromStartPct,2),
            "% dari equity awal. Menutup semua posisi dan pause.");
      CloseAllPositions();
      profitLockTriggered = true;
     }

   return (profitLockTriggered && InpPauseAfterProfitLock);
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   UpdateDashboard(); // selalu jalan tiap tick, independen dari early-return logic trading di bawah

   MqlDateTime dt; TimeToStruct(TimeCurrent(), dt);
   dt.hour=0; dt.min=0; dt.sec=0;
   if(StructToTime(dt) != currentDay) ResetDailyState();

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);

   // --- GLOBAL PROFIT LOCK: proteksi agar equity yg sudah naik besar tidak balik habis ---
   if(CheckGlobalProfitLock(equity)) return;

   // --- KILL SWITCH ---
   if(InpEnableKillSwitch)
     {
      if(equity > peakEquityToday) peakEquityToday = equity;
      double floatingDDPct = (peakEquityToday>0) ? (peakEquityToday-equity)/peakEquityToday*100.0 : 0;

      if(!killSwitchTriggeredToday && floatingDDPct >= InpMaxFloatingDrawdownPercent)
        {
         Print("KILL SWITCH AKTIF: floating drawdown ", DoubleToString(floatingDDPct,2),
               "% dari peak equity harian. Menutup semua posisi.");
         CloseAllPositions();
         killSwitchTriggeredToday = true;
        }

      if(killSwitchTriggeredToday && InpPauseAfterKillSwitch) return;
     }

   // guard harian
   double dailyLossPct = (dayStartEquity>0) ? (dayStartEquity-equity)/dayStartEquity*100.0 : 0;
   if(tradesToday >= InpMaxTradesPerDay) return;
   if(consecLosses >= InpMaxConsecLosses) return;
   if(dailyLossPct >= InpMaxDailyLossPercent) return;

   // PENTING: dulu ada gate "proses hanya di bar baru" di sini (if barTime==lastEntryBarTime return).
   // Ini menyebabkan sinyal yg baru valid di TENGAH bar (bukan pas bar mulai) terlewat -
   // dashboard sudah nunjukin "SIAP ENTRY" (dihitung tiap tick) tapi logic order tetap nunggu
   // bar berikutnya, dan pas itu kondisi keburu berubah lagi. Sekarang entry dievaluasi TIAP TICK,
   // konsisten dgn dashboard. Duplikasi entry tetap aman krn initialLongSignal/ShortSignal
   // mensyaratkan curDir==0 (baru re-check curDir tiap kali dari posisi live), dan pyramid add
   // sudah py sendiri throttle via InpPyramidMinBarsBetween/InpPyramidMinAtrMove.
   datetime barTime = iTime(_Symbol, InpEntryTF, 0);

   int openCount = CountOpenPositions();
   if(InpUseTrailing && openCount>0) ManageTrailing();

   lastEntryBarTime = barTime;

   //--- ambil data indikator ---
   double emaFast[2], emaSlow[2], emaBias[1], atrBuf[1], bbMid[1], bbUpper[1], bbLower[1], adxBuf[1];
   ArraySetAsSeries(emaFast,true); ArraySetAsSeries(emaSlow,true);
   ArraySetAsSeries(emaBias,true); ArraySetAsSeries(atrBuf,true);
   ArraySetAsSeries(bbMid,true);   ArraySetAsSeries(bbUpper,true); ArraySetAsSeries(bbLower,true);
   ArraySetAsSeries(adxBuf,true);

   if(CopyBuffer(hEmaFastLTF,0,0,2,emaFast) < 2) return;
   if(CopyBuffer(hEmaSlowLTF,0,0,2,emaSlow) < 2) return;
   if(CopyBuffer(hEmaBiasHTF,0,0,1,emaBias) < 1) return;
   if(CopyBuffer(hAtrLTF,0,0,1,atrBuf) < 1) return;
   if(CopyBuffer(hBBLTF,0,0,1,bbMid) < 1) return;
   if(CopyBuffer(hBBLTF,1,0,1,bbUpper) < 1) return;
   if(CopyBuffer(hBBLTF,2,0,1,bbLower) < 1) return;
   if(CopyBuffer(hAdxLTF,0,0,1,adxBuf) < 1) return; // buffer 0 = ADX utama

   double atr = atrBuf[0];
   double adx = adxBuf[0];
   double bbWidthPct = (bbMid[0]>0) ? (bbUpper[0]-bbLower[0]) / bbMid[0] * 100.0 : 0;

   double pointsAtr = atr / _Point;
   if(pointsAtr < InpMinAtrPips) return;
   if(bbWidthPct < InpMinBBWidthPct) return;

   double curAsk = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double curBid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spreadUSD = curAsk - curBid;

   if(InpLogSpreadDebug)
      Print("[SpreadDebug] Ask=", DoubleToString(curAsk,2), " Bid=", DoubleToString(curBid,2),
            " Spread=", DoubleToString(spreadUSD,2), " USD | Batas InpMaxSpreadUSD=", DoubleToString(InpMaxSpreadUSD,2));

   if(InpUseSpreadFilter && spreadUSD > InpMaxSpreadUSD) return;

   if(InpUseSessionFilter)
     {
      MqlDateTime tdt;
      TimeToStruct(TimeCurrent(), tdt);
      int hour = tdt.hour;
      bool inSession;
      if(InpSessionStartHour <= InpSessionEndHour)
         inSession = (hour >= InpSessionStartHour && hour < InpSessionEndHour);
      else
         inSession = (hour >= InpSessionStartHour || hour < InpSessionEndHour);
      if(!inSession) return;
     }

   double price   = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double vwap    = CalcSessionVWAP();
   double stochRsi= CalcStochRSI();
   double htfPrice= iClose(_Symbol, InpBiasTF, 0);

   UpdateVwapLine(vwap, barTime);

   bool biasLong  = (htfPrice > emaBias[0]);
   bool biasShort = (htfPrice < emaBias[0]);

   bool emaCrossUp   = (emaFast[1] <= emaSlow[1]) && (emaFast[0] > emaSlow[0]);
   bool emaCrossDown = (emaFast[1] >= emaSlow[1]) && (emaFast[0] < emaSlow[0]);

   SignalScore scoreLong  = ComputeSignalScore(true,  emaFast[0], emaSlow[0], adx, stochRsi, price, vwap, atr);
   SignalScore scoreShort = ComputeSignalScore(false, emaFast[0], emaSlow[0], adx, stochRsi, price, vwap, atr);

   int curDir = GetOpenDirection(); // 1 = long, -1 = short, 0 = tidak ada posisi

   // --- Tutup semua posisi jika reversal EMA terkonfirmasi (tren benar-benar habis) ---
   if(InpCloseOnTrendReversal)
     {
      if(curDir==1 && emaCrossDown)
        {
         Print("Reversal terkonfirmasi (EMA cross turun) saat posisi LONG -> tutup semua posisi.");
         CloseAllPositions();
         curDir = 0;
        }
      else if(curDir==-1 && emaCrossUp)
        {
         Print("Reversal terkonfirmasi (EMA cross naik) saat posisi SHORT -> tutup semua posisi.");
         CloseAllPositions();
         curDir = 0;
        }
     }

   // --- Sinyal ENTRY AWAL ---
   // Sebelumnya WAJIB pas momen emaCrossUp/emaCrossDown -> momen itu jarang terjadi,
   // jadi entry sangat jarang meski tren sedang berjalan panjang.
   // Sekarang: cukup skor gabungan (EMA+ADX+StochRSI+VWAP) tembus InpMinEntryScore,
   // TIDAK harus pas di bar cross-nya, dan TIDAK butuh AND keras semua indikator lolos.
   // emaCrossUp/Down masih dipakai di bagian lain (deteksi reversal utk auto-close).
   bool initialLongSignal  = (curDir==0) && biasLong  && (scoreLong.total  >= InpMinEntryScore);
   bool initialShortSignal = (curDir==0) && biasShort && (scoreShort.total >= InpMinEntryScore);

   // --- Sinyal ENTRY TAMBAHAN / PYRAMIDING (tren masih valid, BUKAN butuh cross ulang) ---
   bool pyramidAddLong  = false;
   bool pyramidAddShort = false;
   bool pyramidBlockedByMargin=false, pyramidBlockedBySpacing=false, pyramidBlockedByMove=false;

   if(InpEnablePyramiding && curDir != 0)
     {
      double freeMarginPct = (equity>0) ? AccountInfoDouble(ACCOUNT_MARGIN_FREE)/equity*100.0 : 0;
      int openCountNow = CountOpenPositions();
      bool marginOK = (freeMarginPct > InpMinFreeMarginBuffer) && (openCountNow < InpMaxPyramidPositions);

      long barSeconds = (long)PeriodSeconds(InpEntryTF);
      bool barSpacingOK = (lastPyramidEntryBarTime==0) ||
                          ((barTime - lastPyramidEntryBarTime) >= (long)InpPyramidMinBarsBetween * barSeconds);

      bool priceMoveOK;
      if(curDir==1)
         priceMoveOK = (lastPyramidEntryPrice<=0) || ((price - lastPyramidEntryPrice) >= InpPyramidMinAtrMove*atr);
      else
         priceMoveOK = (lastPyramidEntryPrice<=0) || ((lastPyramidEntryPrice - price) >= InpPyramidMinAtrMove*atr);

      pyramidBlockedByMargin  = !marginOK;
      pyramidBlockedBySpacing = !barSpacingOK;
      pyramidBlockedByMove    = !priceMoveOK;

      if(marginOK && barSpacingOK && priceMoveOK)
        {
         if(curDir==1  && scoreLong.total  >= InpMinPyramidScore) pyramidAddLong  = true;
         if(curDir==-1 && scoreShort.total >= InpMinPyramidScore) pyramidAddShort = true;
        }
     }

   bool finalLongSignal  = initialLongSignal  || pyramidAddLong;
   bool finalShortSignal = initialShortSignal || pyramidAddShort;

   // --- DEBUG LOG: kalau tidak ada entry/pyramid yg fire, cetak breakdown skornya ke Journal ---
   if(InpEnableDebugLog && !finalLongSignal && !finalShortSignal && barTime != lastDebugLogBarTime)
     {
      lastDebugLogBarTime = barTime; // throttle: 1x print per bar meski logic entry jalan tiap tick
      string reasons = "";
      if(!biasLong && !biasShort) reasons += "BiasHTF_netral;";
      if(curDir==0)
        {
         if(biasLong)
            reasons += StringFormat("Score_LONG=%.0f/%.0f_[E%.0f_A%.0f_S%.0f_V%.0f];",
                       scoreLong.total, InpMinEntryScore, scoreLong.emaScore, scoreLong.adxScore, scoreLong.stochScore, scoreLong.vwapScore);
         if(biasShort)
            reasons += StringFormat("Score_SHORT=%.0f/%.0f_[E%.0f_A%.0f_S%.0f_V%.0f];",
                       scoreShort.total, InpMinEntryScore, scoreShort.emaScore, scoreShort.adxScore, scoreShort.stochScore, scoreShort.vwapScore);
        }
      else // sedang ada posisi, cek kenapa pyramid tidak nambah
        {
         if(pyramidBlockedByMargin)  reasons += "Pyramid_blocked:MarginBuffer_atau_MaxPosisi;";
         if(pyramidBlockedBySpacing) reasons += "Pyramid_blocked:JarakBar_blm_cukup;";
         if(pyramidBlockedByMove)    reasons += "Pyramid_blocked:HargaBlm_gerak_cukup_jauh;";
         if(!pyramidBlockedByMargin && !pyramidBlockedBySpacing && !pyramidBlockedByMove)
           {
            if(curDir==1)
               reasons += StringFormat("Pyramid_Score_LONG=%.0f/%.0f_[E%.0f_A%.0f_S%.0f_V%.0f];",
                          scoreLong.total, InpMinPyramidScore, scoreLong.emaScore, scoreLong.adxScore, scoreLong.stochScore, scoreLong.vwapScore);
            if(curDir==-1)
               reasons += StringFormat("Pyramid_Score_SHORT=%.0f/%.0f_[E%.0f_A%.0f_S%.0f_V%.0f];",
                          scoreShort.total, InpMinPyramidScore, scoreShort.emaScore, scoreShort.adxScore, scoreShort.stochScore, scoreShort.vwapScore);
           }
        }
      if(reasons=="") reasons="Cek_manual(kombinasi_filter_lain)";
      PrintFormat("[NoEntry %s] dir=%d bias=%s/%s adx=%.1f stoch=%.1f | %s",
                  TimeToString(barTime, TIME_DATE|TIME_MINUTES), curDir,
                  biasLong?"L":"-", biasShort?"S":"-", adx, stochRsi, reasons);
     }

   if((finalLongSignal || finalShortSignal) && !CanOpenMoreThisBar(barTime))
     {
      if(InpEnableDebugLog && barTime != lastDebugLogBarTime)
         PrintFormat("[EntryLimit %s] Maksimum entry per bar tercapai: %d/%d",
                     TimeToString(barTime, TIME_DATE|TIME_MINUTES), entriesThisBar, InpMaxEntriesPerBar);
      return;
     }

   if(finalLongSignal)
     {
      if(OpenTrade(ORDER_TYPE_BUY, atr))
        {
         RegisterEntryForBar(barTime);
         lastPyramidEntryPrice   = price;
         lastPyramidEntryBarTime = barTime;
        }
     }
   else if(finalShortSignal)
     {
      if(OpenTrade(ORDER_TYPE_SELL, atr))
        {
         RegisterEntryForBar(barTime);
         lastPyramidEntryPrice   = price;
         lastPyramidEntryBarTime = barTime;
        }
     }
  }

//+------------------------------------------------------------------+
bool CanOpenMoreThisBar(datetime barTime)
  {
   if(currentEntryLimitBarTime != barTime)
     {
      currentEntryLimitBarTime = barTime;
      entriesThisBar = 0;
     }

   return (InpMaxEntriesPerBar <= 0) || (entriesThisBar < InpMaxEntriesPerBar);
  }

//+------------------------------------------------------------------+
void RegisterEntryForBar(datetime barTime)
  {
   if(currentEntryLimitBarTime != barTime)
     {
      currentEntryLimitBarTime = barTime;
      entriesThisBar = 0;
     }

   entriesThisBar++;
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
         Print("Gagal menutup posisi #", ticket, ": ", trade.ResultRetcodeDescription());
     }
   // reset state pyramiding karena semua posisi sudah ditutup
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
     {
      lots = InpFixedLot;
     }
   else if(InpLotMode == LOT_MODE_FULL_MARGIN)
     {
      lots = CalcFullMarginLot(orderType, entryPrice, minLot, maxLot, lotStep);
     }
   else // LOT_MODE_RISK_PERCENT
     {
      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      double riskMoney = equity * (InpRiskPercent/100.0);

      double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tickSize<=0 || tickValue<=0) return minLot;

      double lossPerLot = (slDistancePrice/tickSize) * tickValue;
      if(lossPerLot<=0) return minLot;

      lots = riskMoney/lossPerLot;
     }

   lots = NormalizeLotVolume(MathFloor(lots/lotStep)*lotStep);
   if(lots<minLot) lots = minLot;
   if(lots>maxLot) lots = maxLot;
   return NormalizeLotVolume(lots);
  }

//+------------------------------------------------------------------+
double NormalizeLotVolume(double lots)
  {
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(lotStep <= 0) return lots;

   int digits = 0;
   double step = lotStep;
   while(digits < 8 && MathAbs(step - MathRound(step)) > 0.00000001)
     {
      step *= 10.0;
      digits++;
     }

   return NormalizeDouble(lots, digits);
  }

//+------------------------------------------------------------------+
double CalcFullMarginLot(ENUM_ORDER_TYPE orderType, double entryPrice,
                          double minLot, double maxLot, double lotStep)
  {
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   double usableMargin = freeMargin * (InpFullMarginUsagePercent/100.0);

   double marginForMinLot;
   if(!OrderCalcMargin(orderType, _Symbol, minLot, entryPrice, marginForMinLot) || marginForMinLot<=0)
     {
      Print("[FullMargin] OrderCalcMargin gagal utk minLot, pakai minLot=", minLot);
      return minLot;
     }

   double marginPerLot = marginForMinLot / minLot;
   if(marginPerLot<=0) return minLot;

   double lots = usableMargin / marginPerLot;
   lots = NormalizeLotVolume(MathFloor(lots/lotStep)*lotStep);

   Print("[FullMargin] freeMargin=", DoubleToString(freeMargin,2),
         " usableMargin=", DoubleToString(usableMargin,2),
         " marginPerLot(", DoubleToString(minLot,2), " lot)=", DoubleToString(marginForMinLot,2),
         " lotsAwal=", DoubleToString(lots,2));

   double marginCheck;
   while(lots > minLot)
     {
      if(OrderCalcMargin(orderType, _Symbol, lots, entryPrice, marginCheck) && marginCheck <= usableMargin)
         break;
      lots = NormalizeLotVolume(lots - lotStep);
     }

   if(lots<minLot)
     {
      Print("[FullMargin] PERINGATAN: usableMargin (", DoubleToString(usableMargin,2),
            ") tidak cukup utk minLot (butuh ", DoubleToString(marginForMinLot,2),
            "). Order kemungkinan akan ditolak broker karena margin tidak cukup.");
      lots = minLot;
     }
   if(lots>maxLot) lots = maxLot;
   return NormalizeLotVolume(lots);
  }

//+------------------------------------------------------------------+
// Buka posisi. Return true kalau order sukses (dipakai OnTick utk update
// state pyramiding: harga & waktu bar entry terakhir).
//+------------------------------------------------------------------+
bool OpenTrade(ENUM_ORDER_TYPE type, double atr)
  {
   double price = (type==ORDER_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                                          : SymbolInfoDouble(_Symbol, SYMBOL_BID);

   double lots;
   if(InpLotMode == LOT_MODE_RISK_PERCENT)
     {
      double atrEstDistance = atr * 1.5;
      lots = CalcLotSize(atrEstDistance, type, price);
     }
   else
     {
      lots = CalcLotSize(0, type, price);
     }

   // SL leg pertama = InpSLAccountPercent, tiap sudah ada 1 leg terbuka SL leg
   // berikutnya dikecilkan InpSLShrinkPerLeg, dengan batas bawah InpSLMinPercent.
   // Tujuannya: agregat risiko seluruh leg pyramid tidak meledak proporsional
   // dgn jumlah posisi (leg belakangan otomatis lebih "hati-hati").
   int existingLegs = CountOpenPositions(); // posisi yg SUDAH terbuka SEBELUM entry ini
   double dynSLPercent = MathMax(InpSLMinPercent, InpSLAccountPercent - existingLegs*InpSLShrinkPerLeg);

   double slDistance = CalcDistanceByEquityPercent(lots, dynSLPercent);
   if(slDistance <= 0)
     {
      Print("Gagal menghitung jarak SL berbasis % modal, order dibatalkan");
      return false;
     }

   double tpDistance;
   if(InpUseAccountPercentTP)
      tpDistance = CalcDistanceByEquityPercent(lots, InpTPAccountPercent);
   else
      tpDistance = slDistance * InpRiskRewardRatio;

   if(tpDistance <= 0) tpDistance = slDistance * InpRiskRewardRatio;

   double sl = (type==ORDER_TYPE_BUY) ? price - slDistance : price + slDistance;
   double tp = (type==ORDER_TYPE_BUY) ? price + tpDistance : price - tpDistance;

   bool ok;
   if(type==ORDER_TYPE_BUY)
      ok = trade.Buy(lots, _Symbol, price, sl, tp, "XAUUSD_MTF_Scalper long");
   else
      ok = trade.Sell(lots, _Symbol, price, sl, tp, "XAUUSD_MTF_Scalper short");

   if(ok) tradesToday++;
   else   Print("Order gagal: ", trade.ResultRetcodeDescription(),
                " | retcode=", trade.ResultRetcode(),
                " | lots=", DoubleToString(lots,2),
                " | freeMargin=", DoubleToString(AccountInfoDouble(ACCOUNT_MARGIN_FREE),2));

   if(ok)
      Print("Order sukses leg #", existingLegs+1, " | SL%=", DoubleToString(dynSLPercent,2),
            " (base ", DoubleToString(InpSLAccountPercent,2), " - ", existingLegs, " x ", DoubleToString(InpSLShrinkPerLeg,2), ")",
            " | lots=", DoubleToString(lots,2));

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
     {
      Print("[SL/TP] Jarak dihitung (", DoubleToString(distance,2),
            ") lebih sempit dari floor minimum (", DoubleToString(minDistance,2),
            "), dipakai floor-nya. Lot=", DoubleToString(lots,2));
      distance = minDistance;
     }

   return distance;
  }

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

      // --- GATE: trailing baru mulai aktif kalau posisi ini SUDAH untung >= ambang.
      // Sebelum itu, SL dibiarkan diam di posisi awal (dynamic %) - tidak digeser sama sekali.
      double posProfit = PositionGetDouble(POSITION_PROFIT);
      double posProfitPct = (equity>0) ? posProfit/equity*100.0 : 0;
      if(posProfitPct < InpTrailingActivatePercent) continue;

      double curPrice = (type==POSITION_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);

      // --- FIX BUG UTAMA: dulu trailDist dipakai mentah2 tanpa floor, bisa jadi lebih
      // ketat dari batas aman manapun (termasuk lebih ketat dari floor SL awal sendiri).
      // Sekarang floor yg sama dgn CalcDistanceByEquityPercent() ikut diberlakukan di sini.
      long stopLevelPoints = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
      double minDistanceBroker = stopLevelPoints * _Point;
      double minDistancePct    = curPrice * (InpMinStopDistancePercent/100.0);
      double flooredTrailDist  = MathMax(trailDist, MathMax(minDistanceBroker, minDistancePct));

      // --- Level profit minimum yg DIJAMIN begitu trailing aktif (floor, tdk pernah mundur dr sini)
      double lockDistance = CalcDistanceByEquityPercent(lots, InpTrailingLockPercent);

      if(type==POSITION_TYPE_BUY)
        {
         double lockSL    = openPrice + lockDistance;
         double atrTrailSL= curPrice  - flooredTrailDist;
         double newSL     = MathMax(lockSL, atrTrailSL); // ambil yg paling menguntungkan (tertinggi), tapi tdk pernah di bawah lockSL
         if(newSL > curSL + _Point || curSL==0)
            trade.PositionModify(ticket, newSL, curTP);
        }
      else if(type==POSITION_TYPE_SELL)
        {
         double lockSL    = openPrice - lockDistance;
         double atrTrailSL= curPrice  + flooredTrailDist;
         double newSL     = MathMin(lockSL, atrTrailSL); // ambil yg paling menguntungkan (terendah), tapi tdk pernah di atas lockSL
         if(newSL < curSL - _Point || curSL==0)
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

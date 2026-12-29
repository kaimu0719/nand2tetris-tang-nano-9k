class SymbolTable
  def initialize
    @table = {}

    # 予約済みシンボル
    @table["SP"]   = 0
    @table["LCL"]  = 1
    @table["ARG"]  = 2
    @table["THIS"] = 3
    @table["THAT"] = 4

    # R0~R15の登録
    0.upto(15) do |i|
      @table["R#{i}"] = i
    end

    # スクリーンとキーボード
    @table["SCREEN"] = 16384
    @table["KBD"] = 24576

    # Tang Nano 9K の I/O デバイス（04_Machine_Language/Readme.md のメモリマップ）
    %w[LED BUT UART_TX UART_RX SPI SRAM_A SRAM_D GO LCD8 LCD16 RTP
       DEBUG0 DEBUG1 DEBUG2 DEBUG3 DEBUG4].each_with_index do |name, i|
      @table[name] = 4096 + i
    end
  end

  def addEntry(symbol, address)
    @table[symbol] = address
  end

  def contains?(symbol)
    @table.key?(symbol)
  end

  def getAddress(symbol)
    @table[symbol]
  end
end

# 使用方法: ruby main.rb Prog.asm
# 出力: Prog.hack

require_relative "parser"
require_relative "code"
require_relative "symbol_table"

class HackAssembler
  def initialize(file_path)
    @file_path = file_path
    @parser = Parser.new(file_path)
    @code = Code.new
    @symbol_table = SymbolTable.new

    # ROMのアドレス15まではすでに使用されているのでアドレス16から新規に登録していく
    @next_variable_address = 16
  end

  # 第1パス: ラベル定義 (XXX) を走査し、ラベル -> ROMアドレス を symbol_table に登録する。
  # ラベル定義自身は命令ではないのでROMアドレスを進めない。
  def first_pass
    rom_address = 0

    while @parser.has_more_lines?
      @parser.advance

      case @parser.instruction_type
      when Parser::L_INSTRUCTION
        symbol = @parser.symbol

        # 予約シンボルや既出のラベルと重なると、別の番地へ飛ぶコードになってしまう
        abort "Error: label (#{symbol}) is already defined" if @symbol_table.contains?(symbol)
        @symbol_table.addEntry(symbol, rom_address)
      else
        # A命令またはC命令の場合はROMアドレスを加算する
        rom_address += 1
      end
    end
  end

  # 第2パス: 16bitバイナリの行の配列を返す。
  # A命令のシンボルは symbol_table で解決し、未知のシンボルは変数として16番地以降に割り当てる。
  def second_pass
    # 最初から解析をやり直すためparserのインスタンスを再生成している
    @parser = Parser.new(@file_path)

    binary_lines = []

    while @parser.has_more_lines?
      @parser.advance

      case @parser.instruction_type
      when Parser::A_INSTRUCTION
        symbol = @parser.symbol

        if symbol.match?(/^\d+$/)
          # 数値リテラル
          address = symbol.to_i
          abort "Error: constant out of range (0-32767): @#{symbol}" if address > 32767
        elsif @symbol_table.contains?(symbol)
          # 既知シンボル(ラベル / 予約シンボル / 既出の変数)
          address = @symbol_table.getAddress(symbol)
        else
          # 新規の変数シンボル -> 16番地以降に割り当て
          @symbol_table.addEntry(symbol, @next_variable_address)
          address = @next_variable_address
          @next_variable_address += 1
        end

        binary_lines << format("%016b", address)

      when Parser::C_INSTRUCTION
        begin
          comp_bits = @code.comp(@parser.comp)
          dest_bits = @code.dest(@parser.dest)
          jump_bits = @code.jump(@parser.jump)
        rescue KeyError
          abort "Error: invalid instruction: #{@parser.current_command}"
        end
        binary_lines << "111" + comp_bits + dest_bits + jump_bits

      when Parser::L_INSTRUCTION
        # ラベル定義は出力しない(第1パスで登録済み)
      end
    end

    binary_lines
  end

  # 2パスでアセンブルする
  def assemble
    first_pass
    binary_lines = second_pass

    # すべて変換できてから書き出す(エラー時に書きかけのファイルを残さない)
    output_file_path = @file_path.sub(/\.asm$/, ".hack")
    File.write(output_file_path, binary_lines.join("\n") + "\n")
    puts "✅ Assembled successfully: #{output_file_path}"
  end
end

if ARGV.length != 1 || !ARGV[0].end_with?(".asm")
  abort "Usage: ruby main.rb Prog.asm"
end

assembler = HackAssembler.new(ARGV[0])
assembler.assemble

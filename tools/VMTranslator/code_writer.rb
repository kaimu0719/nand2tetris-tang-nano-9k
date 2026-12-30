class CodeWriter
  C_PUSH = :C_PUSH
  C_POP  = :C_POP

  # call / return の共通処理のラベル。VMコードから作られるラベルと重ならない名前にする
  CALL_ROUTINE   = "$$CALL"
  RETURN_ROUTINE = "$$RETURN"

  BASE_SYMBOLS = {
    "local" => "LCL", "argument" => "ARG", "this" => "THIS", "that" => "THAT"
  }.freeze

  # C命令だけで書き込める定数
  C_CONSTANTS = [0, 1, -1].freeze

  # x - y の結果(Dレジスタ)に対するジャンプ条件と、その否定
  JUMPS         = { "eq" => "JEQ", "lt" => "JLT", "gt" => "JGT" }.freeze
  INVERTED_JUMP = {
    "JEQ" => "JNE", "JNE" => "JEQ",
    "JLT" => "JGE", "JGE" => "JLT",
    "JGT" => "JLE", "JLE" => "JGT"
  }.freeze

  # 保留中の値(まだスタックに書き込んでいない値)
  # kind = :d     Dレジスタに入っている値
  #        :cond  Dレジスタの値を 0 と比べた結果(jump はジャンプ条件)
  #        :const 定数(number)
  #        :mem   segment[index] の値。comp は読み出すときの計算(M, M+1, M-1, !M, -M)
  Value = Struct.new(:kind, :number, :segment, :index, :comp, :jump, keyword_init: true)

  # 書き込み用のファイルを生成する
  def initialize(output_asm_path)
    @output_file = File.open(output_asm_path, "w")
    @label_seq = 0
    @file_basename = nil
    @current_function = nil
    @uses_return = false

    # 呼び出しの種類([関数名, nArgs])ごとの、共通処理のラベル
    @call_stubs = {}

    # push された値は、すぐにはスタックに書き込まずここに保留する(最大2個、末尾がスタックの一番上)
    # 次の命令がその値を使うときは、スタックを通さずに直接使える
    # Dレジスタを使う値(:d, :cond)は1個だけで、必ず先頭に入る
    @pending = []

    # スタックの一番上に、捨ててよい値が1個残っているか(SP がまだ1つ大きいか)
    @garbage = false

    # Dレジスタに入っていると分かっている定数(分からないときは nil)
    @d_constant = nil
  end

  def set_file_name(vm_file_path)
    @file_basename = File.basename(vm_file_path, ".vm")
  end

  # ブートストラップ
  # SP: 256
  # call Sys.init 0
  def write_init
    emit <<~ASM
      @256
      D=A
      @SP
      M=D
    ASM

    write_call("Sys.init", 0)
  end

  # pushまたはpopコマンドのとき、VMコードに応じだアセンブリコードを書き込む
  def write_push_pop(command:, segment:, index:)
    case command
    when C_PUSH
      push_value value_of(segment, index.to_i)
    when C_POP
      write_pop(segment, index.to_i)
    end
  end

  def write_arithmetic(command)
    case command
    when "add", "sub", "and", "or"
      write_binary(command)
    when "neg", "not"
      write_unary(command)
    when "eq", "gt", "lt"
      # x - y を計算して、結果を 0 と比べる条件として保留する
      write_binary("sub")
      load_top
      @pending = [Value.new(kind: :cond, jump: JUMPS.fetch(command))]
    end
  end

  # 配列の読み出し: pop pointer 1, push that 0
  # スタックの一番上の値をアドレスとして、そのメモリの値を読み出す
  # THAT には書き込まない(main.rb で、後から使われないことを確かめている)
  def write_array_read
    load_top
    emit <<~ASM
      A=D
      D=M
    ASM
  end

  # 配列への書き込み: pop temp 0, pop pointer 1, push temp 0, pop that 0
  # スタックの上から順に、書き込む値、書き込み先のアドレスが入っている
  # temp 0 と THAT には書き込まない(main.rb で、後から使われないことを確かめている)
  def write_array_store
    if @pending.size == 2
      write_array_store_to_pending_address
    else
      # アドレスはスタックにある
      comp = comp_for_store
      settle_stack
      emit <<~ASM
        @SP
        AM=M-1
        A=M
        M=#{comp}
      ASM
    end

    @pending = []
  end

  # スタックの一番上の値を捨てる
  # スタックに書き込み済みのときは SP を戻す必要があるが、すぐ後に push があれば
  # 同じ場所に上書きできるので、ここでは戻さずに覚えておくだけにする
  def write_discard
    return @pending.pop if @pending.any?

    settle_stack
    @garbage = true
  end

  # label コマンド
  # 別の場所からジャンプしてくるので、保留中の値はすべてスタックに書き込んでおく
  def write_label(label)
    flush_stack
    emit <<~ASM
      (#{scope_label(label)})
    ASM
  end

  # if-goto コマンド
  # スタックの一番上の値が 0 じゃない場合にジャンプする
  # 値が比較の結果のときは、-1 / 0 を作らずに比較の条件で直接ジャンプする
  def write_if(label)
    jump = top&.kind == :cond ? top.jump : "JNE"
    load_top unless top&.kind == :cond
    @pending.pop
    settle_stack

    emit <<~ASM
      @#{scope_label(label)}
      D;#{jump}
    ASM
  end

  # goto コマンド
  # @#{scope_label(label)}  指定されたラベルのアドレスを指定する
  # 上記の指定されたアドレスに無条件ジャンプ
  def write_goto(label)
    flush_stack
    emit <<~ASM
      @#{scope_label(label)}
      0;JMP
    ASM
  end

  # function コマンド
  # function <name> <nLocals>
  # 1) (<name>)というラベルを出力
  # 2) local を nLocals 個ぶん 0 で初期化
  def write_function(name, n_locals)
    flush_stack
    emit <<~ASM
      (#{name})
    ASM

    write_zeros(n_locals.to_i)
  end

  # call f nArgs
  # D = return-address だけを入れて、f と nArgs の組ごとの共通処理にジャンプする
  # 引数はスタックで渡すので、保留中の値はすべてスタックに書き込んでおく
  def write_call(name, n_args)
    flush_stack
    stub_label = (@call_stubs[[name, n_args.to_i]] ||= "#{CALL_ROUTINE}$#{name}$#{n_args.to_i}")
    return_label = unique_label("RET")

    emit <<~ASM
      @#{return_label}
      D=A
      @#{stub_label}
      0;JMP
      (#{return_label})
    ASM
  end

  # return コマンド
  # 処理の内容はどの関数でも同じなので、共通処理(RETURN_ROUTINE)にジャンプするだけでよい
  # D = 戻り値
  # スタックに残っている値は、共通処理で SP が呼び出し元の位置に戻るときに捨てられる
  def write_return
    @uses_return = true
    load_top
    @pending = []
    @garbage = false

    emit <<~ASM
      @#{RETURN_ROUTINE}
      0;JMP
    ASM
  end

  # call / return の共通処理を書き込む。すべてのVMコードを変換した後に1回だけ呼ぶ
  def write_shared_routines
    flush_stack
    write_call_stubs
    write_call_routine if @call_stubs.any?
    write_return_routine if @uses_return
  end

  def close
    @output_file.close unless @output_file.closed?
  end

  private

    def unique_label(prefix)
      label = "#{prefix}$#{@label_seq}"
      @label_seq += 1
      label
    end

    def scope_label(label)
      if @current_function && !@current_function.empty?
        # label/goto/if-goto は関数スコープ
        "#{@file_basename}$#{label}"
      else
        # 関数外はファイルスコープで衝突回避
        "#{@file_basename}$#{label}"
      end
    end

    # アセンブリコードを書き込む
    # Dレジスタの値が変わる命令と、別の場所からジャンプしてくるラベルでは、
    # Dレジスタの値が分からなくなるので @d_constant を消す
    def emit(asm)
      @output_file.write(asm)
      @d_constant = nil if asm.match?(/^(\(|[AM]*D[AM]*=)/)
    end

    # --- 保留中の値 ---

    def top
      @pending.last
    end

    def value_of(segment, index)
      if segment == "constant"
        Value.new(kind: :const, number: index)
      else
        Value.new(kind: :mem, segment:, index:, comp: "M")
      end
    end

    # 値を保留する。すでに2個あるときや、比較の結果が残っているときは先に片付ける
    def push_value(value)
      load_top if top&.kind == :cond
      spill_bottom if @pending.size == 2
      @pending.push(value)
    end

    # 保留中の値のうち、下にあるほうをスタックに書き込む
    # @SP     SPのアドレスを指定
    # AM=M+1  SPを+1して、その値をAレジスタにも格納
    # A=A-1   +1する前のSPが指していたアドレスに戻す
    # M=D     値を書き込む
    #
    # 捨ててよい値が残っているときは、SPを変えずにその場所に上書きする
    def spill_bottom
      value = @pending.shift
      comp = c_constant?(value) ? value.number : "D"
      load_value(value) if comp == "D"

      emit(@garbage ? "@SP\nA=M-1\nM=#{comp}\n" : "@SP\nAM=M+1\nA=A-1\nM=#{comp}\n")
      @garbage = false
    end

    # 捨ててよい値が残っているときに、SP を正しい位置に戻す
    def settle_stack
      emit "@SP\nM=M-1\n" if @garbage
      @garbage = false
    end

    # 保留中の値をすべてスタックに書き込み、VMの仕様どおりのスタックにする
    def flush_stack
      spill_bottom while @pending.any?
      settle_stack
    end

    # スタックの一番上の値をDレジスタに入れる。保留中の値はその値だけになる
    # @SP     SPのアドレスを指定
    # AM=M-1  SPを-1して、その値をAレジスタにも格納
    # D=M     スタックの一番上の値を読み出す
    def load_top
      if @pending.empty?
        settle_stack
        emit <<~ASM
          @SP
          AM=M-1
          D=M
        ASM
      else
        spill_bottom if @pending.size == 2
        load_value(top)
      end

      @pending = [Value.new(kind: :d)]
    end

    # 保留中の値をDレジスタに入れる
    def load_value(value)
      case value.kind
      when :const
        load_constant(value.number)
      when :cond
        load_condition(value.jump)
      when :mem
        if value.index > 3 && BASE_SYMBOLS.key?(value.segment)
          emit <<~ASM
            @#{BASE_SYMBOLS[value.segment]}
            D=M
            @#{value.index}
            A=D+A
          ASM
        else
          emit address_of(value)
        end
        emit "D=#{value.comp}\n"
      end
    end

    # 定数をDレジスタに入れる
    # Dレジスタに同じ値か、1だけ違う値が入っているときは、それを利用する
    def load_constant(number)
      return if @d_constant == number

      if C_CONSTANTS.include?(number)
        emit "D=#{number}\n"
      elsif @d_constant == number - 1
        emit "D=D+1\n"
      elsif @d_constant == number + 1
        emit "D=D-1\n"
      elsif number.negative?
        emit "@#{~number}\nD=!A\n"
      else
        emit "@#{number}\nD=A\n"
      end

      @d_constant = number
    end

    # Dレジスタを 0 と比べた結果を、true(-1) か false(0) としてDレジスタに入れる
    def load_condition(jump)
      true_label = unique_label("TRUE")
      end_label  = unique_label("END")

      emit <<~ASM
        @#{true_label}
        D;#{jump}
        D=0
        @#{end_label}
        0;JMP
        (#{true_label})
        D=-1
        (#{end_label})
      ASM
    end

    def c_constant?(value)
      value.kind == :const && C_CONSTANTS.include?(value.number)
    end

    # Dレジスタを変えずに、Aレジスタ(定数)か M(メモリ)として使える値かどうか
    # index が大きいときは A=A+1 を並べるより、スタックを通すほうが短い
    def direct?(value)
      case value.kind
      when :const then true
      when :mem   then value.comp == "M" && near?(value)
      else false
      end
    end

    def near?(value)
      !BASE_SYMBOLS.key?(value.segment) || value.index <= 8
    end

    # Aレジスタを segment[index] のアドレスにする。Dレジスタは変更しない
    # temp は RAMの位置5~12、pointer は THIS/THAT、static はシンボルに直接対応する
    # それ以外は、ベースアドレスから A=A+1 で index の分だけ進める
    def address_of(value)
      index = value.index

      case value.segment
      when "temp"
        "@#{5 + index}\n"
      when "pointer"
        "@#{index.zero? ? "THIS" : "THAT"}\n"
      when "static"
        "@#{@file_basename}.#{index}\n"
      else
        lines = ["@#{BASE_SYMBOLS.fetch(value.segment)}"]
        lines << (index.zero? ? "A=M" : "A=M+1")
        lines.concat(["A=A+1"] * (index - 1)) if index > 1
        lines.join("\n") + "\n"
      end
    end

    # --- 計算 ---

    # x と y の計算。結果はDレジスタに入る
    # y を直接使えるとき:    x をDレジスタに入れて D=D+y の形で計算する
    # y を直接使えないとき:  y をDレジスタに入れて、スタックの x と計算する
    def write_binary(command)
      x, y = @pending if @pending.size == 2

      if x
        # x + y と y + x は同じなので、直接使えるほうを y にする
        if command != "sub" && x.kind != :d && direct?(x) && (x.kind == :const || !direct?(y))
          x, y = y, x
          @pending = [x, y]
        end

        return if increment(command, x, y)
      end

      if top && direct?(top)
        y = @pending.pop
        load_top
        emit operate_on_d(command, y)
      else
        load_top
        settle_stack
        emit <<~ASM
          @SP
          AM=M-1
          D=#{{ "add" => "D+M", "sub" => "M-D", "and" => "D&M", "or" => "D|M" }.fetch(command)}
        ASM
      end
    end

    # メモリの値 +1 / -1 は、読み出すときに D=M+1 / D=M-1 で計算できるので、まだ計算しない
    def increment(command, x, y)
      return false unless x.kind == :mem && x.comp == "M" && y.kind == :const && y.number == 1
      return false unless %w[add sub].include?(command)

      x.comp = command == "add" ? "M+1" : "M-1"
      @pending = [x]
      true
    end

    # Dレジスタと y の計算
    def operate_on_d(command, y)
      sign = { "add" => "+", "sub" => "-", "and" => "&", "or" => "|" }.fetch(command)

      if y.kind == :mem
        address_of(y) + "D=D#{sign}M\n"
      elsif %w[add sub].include?(command) && y.number.zero?
        ""
      elsif %w[add sub].include?(command) && y.number == 1
        "D=D#{sign}1\n"
      elsif y.number.negative?
        "@#{~y.number}\nA=!A\nD=D#{sign}A\n"
      else
        "@#{y.number}\nD=D#{sign}A\n"
      end
    end

    # neg: 符号反転（2の補数）、not: ビット反転
    def write_unary(command)
      sign = command == "neg" ? "-" : "!"

      if top.nil?
        settle_stack
        emit "@SP\nA=M-1\nM=#{sign}M\n"
      elsif top.kind == :const
        # 定数は変換するときに計算しておく(true は push constant 0, not なので -1 になる)
        # -32768 の符号反転は 16bit では -32768 のまま
        number = command == "neg" ? -top.number : ~top.number
        top.number = number == 32768 ? -32768 : number
      elsif top.kind == :cond && command == "not"
        top.jump = INVERTED_JUMP.fetch(top.jump)
      elsif top.kind == :mem && top.comp == "M"
        top.comp = "#{sign}M"
      else
        load_top
        emit "D=#{sign}D\n"
      end
    end

    # --- メモリへの書き込み ---

    # pop segment index
    def write_pop(segment, index)
      target = value_of(segment, index)
      return write_pop_far(target) unless near?(target)

      spill_bottom if @pending.size == 2

      # let i = i + 1; のように、読み出した場所と同じ場所に書き戻すとき
      same_place = top&.kind == :mem && [top.segment, top.index] == [segment, index]
      comp = same_place ? top.comp : comp_for_store

      emit address_of(target) + "M=#{comp}\n"
      @pending = []
    end

    # index が大きいとき
    # アドレスの計算にDレジスタを使うので、先に値をスタックに書き込んでおく
    # 1) (base+index) を R13 に退避
    # 2) stack pop を D に入れる
    # 3) *R13 = D
    def write_pop_far(target)
      flush_stack
      emit <<~ASM
        @#{BASE_SYMBOLS.fetch(target.segment)}
        D=M
        @#{target.index}
        D=D+A
        @R13
        M=D
        @SP
        AM=M-1
        D=M
        @R13
        A=M
        M=D
      ASM
    end

    # スタックの一番上の値を M= で書き込める形にする
    # C命令だけで書き込める定数以外は、Dレジスタに入れる
    def comp_for_store
      return top.number if top && c_constant?(top)

      load_top
      "D"
    end

    # アドレスと値の両方が保留中のときの、配列への書き込み
    def write_array_store_to_pending_address
      address, value = @pending

      if c_constant?(value)
        load_value(address)
        emit "A=D\nM=#{value.number}\n"
      elsif direct?(address) && address.kind == :mem
        load_value(value)
        emit address_of(address) + "A=M\nM=D\n"
      else
        load_value(address)
        emit "@R13\nM=D\n"
        load_value(value)
        emit "@R13\nA=M\nM=D\n"
      end
    end

    # スタックに 0 を count 個積む
    # 3個以上のときは、SP を最後にまとめて進めるほうが短い
    def write_zeros(count)
      return emit("@SP\nAM=M+1\nA=A-1\nM=0\n" * count) if count <= 2

      emit "@SP\nA=M\nM=0\n" + "A=A+1\nM=0\n" * (count - 1) + "D=A+1\n@SP\nM=D\n"
    end

    # --- call / return の共通処理 ---

    # Dレジスタの値をスタックに push
    def push_d
      <<~ASM
        @SP
        AM=M+1
        A=A-1
        M=D
      ASM
    end

    # 呼び出しの種類(関数と nArgs の組)ごとの共通処理
    # R15 = return-address (Dレジスタに入っている)
    # R13 = nArgs + 5
    # D   = f のアドレス
    def write_call_stubs
      @call_stubs.each do |(name, n_args), stub_label|
        emit <<~ASM
          (#{stub_label})
          @R15
          M=D
          @#{n_args + 5}
          D=A
          @R13
          M=D
          @#{name}
          D=A
          @#{CALL_ROUTINE}
          0;JMP
        ASM
      end
    end

    # call の共通処理
    # R14 = f のアドレス (Dレジスタに入っている)
    # push return-address (R15 に入っている)
    # push LCL, ARG, THIS, THAT
    # ARG = SP - R13 (R13 = nArgs + 5)
    # LCL = SP
    # goto *R14
    def write_call_routine
      emit <<~ASM
        (#{CALL_ROUTINE})
        @R14
        M=D
      ASM

      %w[R15 LCL ARG THIS THAT].each do |symbol|
        emit <<~ASM
          @#{symbol}
          D=M
        ASM
        emit push_d
      end

      emit <<~ASM
        @R13
        D=M
        @SP
        D=M-D
        @ARG
        M=D
        @SP
        D=M
        @LCL
        M=D
        @R14
        A=M
        0;JMP
      ASM
    end

    # return の共通処理
    # R15   = 戻り値 (Dレジスタに入っている)
    # FRAME = LCL
    # RET   = *(FRAME - 5)
    # *ARG  = R15 (引数がないときは RET と同じ場所なので、RET を読み出した後に書き込む)
    # SP    = ARG + 1
    # THAT  = *(FRAME - 1)
    # THIS  = *(FRAME - 2)
    # ARG   = *(FRAME - 3)
    # LCL   = *(FRAME - 4)
    # goto RET
    def write_return_routine
      emit <<~ASM
        (#{RETURN_ROUTINE})
        @R15
        M=D

        @LCL
        D=M
        @R13
        M=D

        @5
        A=D-A
        D=M
        @R14
        M=D

        @R15
        D=M
        @ARG
        A=M
        M=D

        @ARG
        D=M+1
        @SP
        M=D

        @R13
        AM=M-1
        D=M
        @THAT
        M=D

        @R13
        AM=M-1
        D=M
        @THIS
        M=D

        @R13
        AM=M-1
        D=M
        @ARG
        M=D

        @R13
        AM=M-1
        D=M
        @LCL
        M=D

        @R14
        A=M
        0;JMP
      ASM
    end
end

require "pathname"
require_relative "parser"
require_relative "code_writer"

class VMTranslator
  Command = Struct.new(:type, :arg1, :arg2) do
    def to_s
      case type
      when Parser::C_PUSH then "push #{arg1} #{arg2}"
      when Parser::C_POP  then "pop #{arg1} #{arg2}"
      else arg1.to_s
      end
    end
  end

  # Jackコンパイラが出力する、配列の読み書きの命令の並び
  ARRAY_READ  = ["pop pointer 1", "push that 0"].freeze
  ARRAY_STORE = ["pop temp 0", "pop pointer 1", "push temp 0", "pop that 0"].freeze

  def initialize(path)
    @path = Pathname(path)
  end

  def translate
    if @path.directory?
      vm_files = @path.children.select { |p| p.extname == ".vm" }.sort
      out_path = @path.join("#{@path.basename}.asm")
      code_writer = CodeWriter.new(out_path.to_s)

      code_writer.write_init

      files = vm_files.to_h { |vm| [vm.to_s, read_commands(vm.to_s)] }
      reachable = reachable_functions(files.values)

      # 実行されない関数は出力しない
      # Sys.init がない場合は、どこから実行されるか分からないので、すべて出力する
      files.transform_values! { |commands| select_functions(commands, reachable) } if reachable
      shorten = !reachable.nil? && array_scratch_only?(files.values)

      files.each do |path, commands|
        code_writer.set_file_name(path)
        translate_commands(commands, code_writer, shorten)
      end

      code_writer.write_shared_routines
      code_writer.close
    else
      out_path = @path.sub_ext(".asm")
      code_writer = CodeWriter.new(out_path.to_s)
      code_writer.set_file_name(@path.to_s)
      translate_commands(read_commands(@path.to_s), code_writer)
      code_writer.write_shared_routines
      code_writer.close
    end
  end

  private

    # 前後の命令を見て変換できるように、ファイルの命令をすべて配列に読み込む
    def read_commands(vm_file_path)
      parser = Parser.new(vm_file_path)
      commands = []

      while parser.has_more_lines?
        parser.advance
        commands << Command.new(parser.command_type, parser.arg1, parser.arg2)
      end

      commands
    end

    # Sys.init から call をたどって、実際に呼ばれる関数名の一覧を返す
    # Sys.init がない場合は nil を返す
    def reachable_functions(files)
      calls = {}

      files.each do |commands|
        function = nil

        commands.each do |command|
          case command.type
          when Parser::C_FUNCTION
            function = command.arg1
            calls[function] = []
          when Parser::C_CALL
            calls[function] << command.arg1 if function
          end
        end
      end

      return nil unless calls.key?("Sys.init")

      reachable = {}
      queue = ["Sys.init"]

      until queue.empty?
        name = queue.pop
        next if reachable[name] || !calls.key?(name)

        reachable[name] = true
        queue.concat(calls[name])
      end

      reachable
    end

    # reachable に含まれる関数の命令だけを残す
    def select_functions(commands, reachable)
      skipping = false

      commands.reject do |command|
        skipping = !reachable[command.arg1] if command.type == Parser::C_FUNCTION
        skipping
      end
    end

    # commands の index 番目から、pattern と同じ並びになっているか
    def match?(commands, index, pattern)
      pattern.each_with_index.all? { |text, i| commands[index + i].to_s == text }
    end

    # temp 0 と THAT の値が、配列の読み書きの並びの外では使われていないことを確かめる
    # 使われていなければ、temp 0 と THAT への書き込みを省ける
    # 手書きのVMコードなどで1か所でも使われていれば、すべて仕様どおりに書き込む
    def array_scratch_only?(files)
      files.all? do |commands|
        index = 0
        ok = true

        while ok && index < commands.size
          size = array_pattern_size(commands, index)
          ok = size.positive? || !uses_array_scratch?(commands[index])
          index += [size, 1].max
        end

        ok
      end
    end

    def array_pattern_size(commands, index)
      [ARRAY_STORE, ARRAY_READ].find { |pattern| match?(commands, index, pattern) }&.size || 0
    end

    def uses_array_scratch?(command)
      return false unless [Parser::C_PUSH, Parser::C_POP].include?(command.type)

      command.arg1 == "that" || ["push temp 0", "push pointer 1"].include?(command.to_s)
    end

    # shorten が true のときは、temp 0 と THAT への書き込みを省いた短い形に変換する
    def translate_commands(commands, code_writer, shorten = false)
      index = 0

      while index < commands.size
        if shorten && match?(commands, index, ARRAY_STORE)
          code_writer.write_array_store
          index += ARRAY_STORE.size
        elsif shorten && match?(commands, index, ARRAY_READ)
          code_writer.write_array_read
          index += ARRAY_READ.size
        elsif shorten && commands[index].to_s == "pop temp 0"
          # do 文: 戻り値を使わずに捨てる
          code_writer.write_discard
          index += 1
        else
          translate_command(commands[index], code_writer)
          index += 1
        end
      end
    end

    def translate_command(command, code_writer)
      case command.type
      when Parser::C_PUSH, Parser::C_POP
        code_writer.write_push_pop(command: command.type, segment: command.arg1, index: command.arg2)
      when Parser::C_LABEL
        code_writer.write_label(command.arg1)
      when Parser::C_GOTO
        code_writer.write_goto(command.arg1)
      when Parser::C_IF_GOTO
        code_writer.write_if(command.arg1)
      when Parser::C_ARITHMETIC
        code_writer.write_arithmetic(command.arg1)
      when Parser::C_FUNCTION
        code_writer.write_function(command.arg1, command.arg2)
      when Parser::C_CALL
        code_writer.write_call(command.arg1, command.arg2)
      when Parser::C_RETURN
        code_writer.write_return
      end
    end
end

VMTranslator.new(ARGV[0]).translate

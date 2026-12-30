require "pathname"
require_relative "parser"
require_relative "code_writer"

class VMTranslator
  def initialize(path)
    @path = Pathname(path)
  end

  def translate
    if @path.directory?
      vm_files = @path.children.select { |p| p.extname == ".vm" }.sort
      out_path = @path.join("#{@path.basename}.asm")
      code_writer = CodeWriter.new(out_path.to_s)

      code_writer.write_init
      reachable = reachable_functions(vm_files)

      vm_files.each do |vm|
        code_writer.set_file_name(vm.to_s)
        translate_file(vm.to_s, code_writer, reachable)
      end

      code_writer.write_shared_routines
      code_writer.close
    else
      out_path = @path.sub_ext(".asm")
      code_writer = CodeWriter.new(out_path.to_s)
      code_writer.set_file_name(@path.to_s)
      translate_file(@path.to_s, code_writer)
      code_writer.write_shared_routines
      code_writer.close
    end
  end

  private

    # Sys.init から call をたどって、実際に呼ばれる関数名の一覧を返す
    # Sys.init がない場合は、どこから実行されるか分からないので nil(すべて出力する)を返す
    def reachable_functions(vm_files)
      calls = {}

      vm_files.each do |vm|
        parser = Parser.new(vm.to_s)
        function = nil

        while parser.has_more_lines?
          parser.advance

          case parser.command_type
          when Parser::C_FUNCTION
            function = parser.arg1
            calls[function] = []
          when Parser::C_CALL
            calls[function] << parser.arg1 if function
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

    # reachable を渡すと、そこに含まれない関数は出力しない
    def translate_file(vm_file_path, code_writer, reachable = nil)
      parser = Parser.new(vm_file_path)
      skipping = false

      while parser.has_more_lines?
        parser.advance

        if reachable && parser.command_type == Parser::C_FUNCTION
          skipping = !reachable[parser.arg1]
        end
        next if skipping

        case parser.command_type
        when Parser::C_PUSH, Parser::C_POP
          code_writer.write_push_pop(command: parser.command_type,segment: parser.arg1, index: parser.arg2)
        when Parser::C_LABEL
          code_writer.write_label(parser.arg1)
        when Parser::C_GOTO
          code_writer.write_goto(parser.arg1)
        when Parser::C_IF_GOTO
          code_writer.write_if(parser.arg1)
        when Parser::C_ARITHMETIC
          code_writer.write_arithmetic(parser.arg1)
        when Parser::C_FUNCTION
          code_writer.write_function(parser.arg1, parser.arg2)
        when Parser::C_CALL
          code_writer.write_call(parser.arg1, parser.arg2)
        when Parser::C_RETURN
          code_writer.write_return
        end
      end
    end
end

VMTranslator.new(ARGV[0]).translate

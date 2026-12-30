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

      vm_files.each do |vm|
        code_writer.set_file_name(vm.to_s)
        translate_file(vm.to_s, code_writer)
      end

      code_writer.close
    else
      out_path = @path.sub_ext(".asm")
      code_writer = CodeWriter.new(out_path.to_s)
      code_writer.set_file_name(@path.to_s)
      translate_file(@path.to_s, code_writer)
      code_writer.close
    end
  end

  private

    def translate_file(vm_file_path, code_writer)
      parser = Parser.new(vm_file_path)

      while parser.has_more_lines?
        parser.advance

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

# frozen_string_literal: true

require 'prism'

# Node wraps Prism's AST.
#
# It exposes the Ripper-style node types (node_type) and helper methods that
# CodeAnalyzer checkers rely on, but the tree itself is built directly from
# Prism nodes. Prism-only constructs get the legacy node types so that
# checker dispatch (start_call, start_method_add_arg, ...) keeps working.
module CodeAnalyzer
  class Node
    BINARY_OPERATORS = %i[== != === =~ !~ < > <= >= <=> + - * / % ** << >> & | ^].freeze
    UNARY_OPERATORS = %i[! ~ +@ -@].freeze
    CONDITION_OPERATORS = %w[&& || and or].freeze

    TOKEN_TYPES = {
      Prism::IntegerNode => :@int,
      Prism::FloatNode => :@float,
      Prism::RationalNode => :@rational,
      Prism::ImaginaryNode => :@imaginary
    }.freeze

    attr_accessor :file
    attr_reader :node_type, :children, :prism_node, :value

    class << self
      def from_prism(node)
        Builder.new.build(node)
      end
    end

    def initialize(node_type, children = [], prism_node: nil, value: nil, line_number: nil, statements: nil, arguments: nil)
      @node_type = node_type
      @children = children
      @prism_node = prism_node
      @value = value
      @line_number = line_number
      @statements = statements
      @arguments = arguments
    end

    def check(visitor)
      visitor.check_node(self)
    end

    def line_number
      return @line_number unless @line_number.nil?

      case node_type
      when :def, :defs, :command, :command_call, :call, :fcall, :method_add_arg, :method_add_block, :var_ref, :vcall,
           :const_ref, :top_const_ref, :const_path_ref, :class, :module, :binary, :alias, :symbol_literal, :symbol,
           :aref, :assoc_new, :string_literal, :assign
        @prism_node ? @prism_node.location.start_line : descendants_line_number
      when :if, :unless, :elsif, :if_mod, :unless_mod, :ifop, :paren, :dot2, :dot3
        children.first&.line_number
      when :unary
        children.last&.line_number
      when :opassign
        operator&.respond_to?(:line_number) ? operator.line_number : nil
      when :hash, :bare_assoc_hash
        hash_pairs&.first&.line_number
      when :massign
        children.first&.line_number
      when :array
        children.first&.line_number
      when :stmts_add
        statements&.last&.line_number
      else
        @prism_node ? @prism_node.location.start_line : nil
      end
    end

    def children
      @children ||= []
    end

    def recursive_children
      children.each do |child|
        yield child
        child.recursive_children { |c| yield c }
      end
    end

    def grep_nodes(options)
      node_type = options[:node_type]
      receiver = options[:receiver]
      message = options[:message]
      to_s = options[:to_s]
      self.recursive_children do |child|
        if (
             !node_type || (node_type.is_a?(Array) ? node_type.include?(child.node_type) : node_type == child.node_type)
           ) &&
             (
               !receiver ||
                 (receiver.is_a?(Array) ? receiver.include?(child.receiver.to_s) : receiver == child.receiver.to_s)
             ) &&
             (
               !message || (message.is_a?(Array) ? message.include?(child.message.to_s) : message == child.message.to_s)
             ) &&
             (!to_s || (to_s.is_a?(Array) ? to_s.include?(child.to_s) : to_s == child.to_s))
          yield child
        end
      end
    end

    def grep_node(options)
      result = CodeAnalyzer::Nil.new
      grep_nodes(options) do |node|
        result = node
        break
      end
      result
    end

    def grep_nodes_count(options)
      count = 0
      grep_nodes(options) { |_node| count += 1 }
      count
    end

    def receiver
      case node_type
      when :assign, :field, :call, :binary, :command_call, :aref_field
        children[0]
      when :method_add_arg, :method_add_block
        children[0]&.receiver
      end
    end

    def module_name
      children[0] if :module == node_type
    end

    def class_name
      children[0] if :class == node_type
    end

    def base_class
      children[1] if :class == node_type && children.size > 2
    end

    def left_value
      children[0] if :assign == node_type
    end

    def right_value
      children[1] if :assign == node_type
    end

    def message
      case node_type
      when :command, :fcall
        children[0]
      when :binary
        operator
      when :command_call, :field, :call
        children[1]
      when :method_add_arg, :method_add_block
        children[0]&.message
      end
    end

    def arguments
      case node_type
      when :command
        children[1]
      when :command_call
        children[2]
      when :method_add_arg
        children[1]&.arguments
      when :method_add_block
        children[0]&.arguments
      when :arg_paren
        children[0]
      when :array
        self
      end
    end

    def argument
      children[1] if :binary == node_type
    end

    def all
      @arguments || (array? ? children : [])
    end

    def conditional_statement
      children[0] if %i[if unless elsif ifop if_mod unless_mod].include?(node_type)
    end

    def all_conditions
      if :binary == node_type && CONDITION_OPERATORS.include?(operator.to_s)
        left, right = children[0], children[1]
        nodes = []
        nodes += boolean_binary?(left) ? left.all_conditions : [left]
        nodes += boolean_binary?(right) ? right.all_conditions : [right]
        nodes
      else
        [self]
      end
    end

    def operator
      case node_type
      when :binary
        @operator_token
      when :opassign
        children[1]
      end
    end

    def method_name
      case node_type
      when :def
        children[0]
      when :defs
        children[1]
      end
    end

    def parameters
      result =
        case node_type
        when :def
          children[1]
        when :defs
          children[2]
        end
      return result unless result.is_a?(Node)
      result.node_type == :paren ? result.children[0] : result
    end

    def body
      case node_type
      when :else
        children[0]
      when :module, :if, :elsif, :unless, :if_mod, :unless_mod, :ifop
        children[1]
      when :class, :def, :defs
        children.last
      end
    end

    def block_node
      children[1] if :method_add_block == node_type
    end

    def statements
      return @statements if @statements

      case node_type
      when :bodystmt
        children[0]&.statements || []
      when :do_block, :brace_block
        children.last&.statements || []
      else
        []
      end
    end

    def exception_classes
      @exception_classes || []
    end

    def exception_variable
      @exception_variable
    end

    def hash_value(key)
      pair = hash_pairs&.find { |pair_node| key == pair_node.key }
      return CodeAnalyzer::Nil.new unless pair

      pair.children[1] || CodeAnalyzer::Nil.new
    end

    def hash_size
      hash_pairs&.size
    end

    def hash_keys
      hash_pairs&.map(&:key)
    end

    def hash_values
      hash_pairs&.map { |pair_node| pair_node.children[1] || CodeAnalyzer::Nil.new }
    end

    def key
      @key if :assoc_new == node_type
    end

    def key_node
      children[0] if :assoc_new == node_type
    end

    def value
      return unless :assoc_new == node_type
      return if @value_node.nil? || @value_node.is_a?(Prism::ImplicitNode)
      return @value if @value_node.is_a?(Prism::ArrayNode)

      @value
    end

    def array_size
      return unless :array == node_type
      return 0 if children.empty?

      size = children.size
      first = children.first
      size += first.array_size if first.node_type == :array && first.array_size
      size
    end

    def array_values
      :array == node_type ? children : []
    end

    def old_method
      children[1]
    end

    def new_method
      children[0]
    end

    def to_object
      case node_type
      when :array
        array_values.map(&:to_s)
      else
        to_s
      end
    end

    def to_s
      case node_type
      when :string_literal
        string_value
      when :symbol_literal
        @value.to_s
      when :@label, :@ident, :@const, :@ivar, :@kw, :@gvar, :@cvar, :@int, :@float, :@rational, :@imaginary,
           :@tstring_content, :@op, :@period, :const_ref
        @value.to_s
      when :var_ref, :var_field
        @value.to_s
      when :const_path_ref
        "#{children[0]}::#{@value}"
      when :top_const_ref
        "::#{@value}"
      when :aref, :aref_field
        "#{children[0]}[#{all.map(&:to_s).join(', ')}]"
      when :call, :field
        "#{receiver}.#{message}"
      when :vcall, :symbol
        children[0] ? children[0].to_s : ''
      when :args_add_block
        children[0] ? children[0].to_s : ''
      when :args_add
        children[0]&.node_type == :args_new ? children[1].to_s : children[0].to_s
      when :dyna_symbol
        ''
      else
        ''
      end
    end

    def const?
      case node_type
      when :@const
        true
      when :var_ref
        @prism_node.is_a?(Prism::ConstantReadNode) || @prism_node.is_a?(Prism::ConstantPathNode)
      else
        false
      end
    end

    def interpolated?
      @prism_node.is_a?(Prism::InterpolatedStringNode) || @prism_node.is_a?(Prism::InterpolatedSymbolNode)
    end

    def present?
      return !!@has_parameters if node_type == :params

      true
    end

    def parenthesized?
      !!@parenthesized
    end

    def blank?
      false
    end

    def remove_line_and_column
      copy = Node.new(node_type, children.map(&:remove_line_and_column), value: @value)
      copy.instance_variable_set(:@key, @key)
      copy
    end

    def ==(other)
      other.is_a?(Node) && equivalence_key == other.equivalence_key
    end
    alias eql? ==

    def hash
      equivalence_key.hash
    end

    def include?(other)
      children.include?(other)
    end

    def equivalence_key
      position = @prism_node ? [location_start_line, location_start_column] : nil
      [@node_type, @value, @key, position, children.map(&:equivalence_key)]
    end

    private

    def location_start_line
      @prism_node.location.start_line
    end

    def location_start_column
      @prism_node.location.start_column
    end

    private

    def array?
      :array == node_type
    end

    def boolean_binary?(node)
      node.is_a?(Node) && node.node_type == :binary && CONDITION_OPERATORS.include?(node.operator.to_s)
    end

    def descendants_line_number
      children.first&.line_number
    end

    def hash_pairs
      @hash_pairs || children.select { |child| child.node_type == :assoc_new || child.node_type == :assoc_splat }
    end

    def string_value
      return '' unless @prism_node.is_a?(Prism::StringNode)

      @prism_node.unescaped
    end

    # Builds a Node tree from Prism nodes.
    class Builder
      def initialize
        @cache = {}
      end

      def build(node)
        return CodeAnalyzer::Nil.new if node.nil?
        return wrap(node.value) if node.is_a?(Prism::ImplicitNode) && node.respond_to?(:value)
        return @cache[node] if @cache.key?(node)

        @cache[node] = case node
                       when Prism::ProgramNode
                         wrap_program(node)
                       when Prism::StatementsNode
                         build_statements(node)
                       when Prism::DefNode
                         wrap_def(node)
                       when Prism::ClassNode
                         wrap_class(node)
                       when Prism::ModuleNode
                         wrap_module(node)
                       when Prism::IfNode
                         wrap_if(node)
                       when Prism::UnlessNode
                         wrap_unless(node)
                       when Prism::ElseNode
                         wrap_else(node)
                       when Prism::CaseNode, Prism::CaseMatchNode
                         wrap_case(node)
                       when Prism::WhenNode, Prism::InNode
                         wrap_when(node)
                       when Prism::WhileNode, Prism::UntilNode
                         wrap_while(node)
                       when Prism::CallNode
                         wrap_call(node)
                       when Prism::AndNode, Prism::OrNode
                         wrap_and_or(node)
                       when Prism::ConstantReadNode
                         token(:var_ref, node.name.to_s, node)
                       when Prism::ConstantPathNode
                         wrap_constant_path(node)
                       when Prism::SelfNode, Prism::TrueNode, Prism::FalseNode, Prism::NilNode
                         wrap_keyword_literal(node)
                       when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode, Prism::ClassVariableReadNode,
                            Prism::GlobalVariableReadNode, Prism::BackReferenceReadNode
                         token(:var_ref, node.name.to_s, node)
                       when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode, Prism::ClassVariableWriteNode,
                            Prism::GlobalVariableWriteNode, Prism::ConstantWriteNode
                         wrap_write(node)
                       when Prism::LocalVariableOperatorWriteNode, Prism::InstanceVariableOperatorWriteNode,
                            Prism::ClassVariableOperatorWriteNode, Prism::GlobalVariableOperatorWriteNode,
                            Prism::ConstantOperatorWriteNode
                         wrap_operator_write(node)
                       when Prism::LocalVariableOrWriteNode, Prism::InstanceVariableOrWriteNode, Prism::ClassVariableOrWriteNode,
                            Prism::GlobalVariableOrWriteNode, Prism::ConstantOrWriteNode
                         wrap_or_write(node, '||=')
                       when Prism::LocalVariableAndWriteNode, Prism::InstanceVariableAndWriteNode,
                            Prism::ClassVariableAndWriteNode, Prism::GlobalVariableAndWriteNode, Prism::ConstantAndWriteNode
                         wrap_or_write(node, '&&=')
                       when Prism::CallOperatorWriteNode
                         wrap_call_operator_write(node)
                       when Prism::CallOrWriteNode
                         wrap_call_or_write(node, '||=')
                       when Prism::CallAndWriteNode
                         wrap_call_or_write(node, '&&=')
                       when Prism::IndexOperatorWriteNode
                         wrap_index_operator_write(node)
                       when Prism::IndexOrWriteNode
                         wrap_index_or_write(node, '||=')
                       when Prism::IndexAndWriteNode
                         wrap_index_or_write(node, '&&=')
                       when Prism::MultiWriteNode
                         wrap_multi_write(node)
                       when Prism::LocalVariableTargetNode, Prism::InstanceVariableTargetNode, Prism::ClassVariableTargetNode,
                            Prism::GlobalVariableTargetNode, Prism::ConstantTargetNode
                         token(:var_field, node.name.to_s, node)
                       when Prism::StringNode
                         wrap_string(node)
                       when Prism::InterpolatedStringNode
                         wrap_interpolated_string(node)
                       when Prism::SymbolNode
                         wrap_symbol(node)
                       when Prism::InterpolatedSymbolNode
                         wrap_interpolated_symbol(node)
                       when Prism::IntegerNode, Prism::FloatNode, Prism::RationalNode, Prism::ImaginaryNode
                         wrap_numeric(node)
                       when Prism::XStringNode
                         token(:xstring_literal, node.unescaped, node)
                       when Prism::InterpolatedXStringNode
                         wrap_interpolated_xstring(node)
                       when Prism::RegularExpressionNode
                         token(:regexp_literal, node.unescaped, node)
                       when Prism::InterpolatedRegularExpressionNode
                         wrap_interpolated_regexp(node)
                       when Prism::RangeNode
                         wrap_range(node)
                       when Prism::ParenthesesNode
                         wrap_parentheses(node)
                       when Prism::ArrayNode
                         wrap_array(node)
                       when Prism::HashNode
                         wrap_hash(node, :hash)
                       when Prism::KeywordHashNode
                         wrap_hash(node, :bare_assoc_hash)
                       when Prism::AssocNode
                         wrap_assoc(node)
                       when Prism::AssocSplatNode
                         wrap_assoc_splat(node)
                       when Prism::AliasMethodNode
                         wrap_alias(node)
                       when Prism::AliasGlobalVariableNode
                         Node.new(:var_alias, [wrap(node.new_name), wrap(node.old_name)], prism_node: node)
                       when Prism::UndefNode
                         Node.new(:undef, node.names.map { |name| wrap(name) }, prism_node: node)
                       when Prism::ReturnNode
                         Node.new(:return, build_optional_args(node.arguments), prism_node: node)
                       when Prism::BreakNode
                         Node.new(:break, build_optional_args(node.arguments), prism_node: node)
                       when Prism::NextNode
                         Node.new(:next, build_optional_args(node.arguments), prism_node: node)
                       when Prism::RedoNode
                         Node.new(:redo, [], prism_node: node)
                       when Prism::RetryNode
                         Node.new(:retry, [], prism_node: node)
                       when Prism::SuperNode
                         Node.new(:super, build_optional_args(node.arguments), prism_node: node)
                       when Prism::ForwardingSuperNode
                         Node.new(:zsuper, [], prism_node: node)
                       when Prism::YieldNode
                         Node.new(:yield, build_optional_args(node.arguments), prism_node: node)
                       when Prism::DefinedNode
                         Node.new(:defined, [wrap(node.value)], prism_node: node)
                       when Prism::SplatNode
                         Node.new(:splat, [wrap(node.expression)], prism_node: node)
                       when Prism::BlockArgumentNode
                         node.expression ? wrap(node.expression) : CodeAnalyzer::Nil.new
                       when Prism::BeginNode
                         wrap_begin(node)
                       when Prism::RescueNode
                         wrap_rescue(node)
                       when Prism::EnsureNode
                         Node.new(:ensure, [build_statements(node.statements)], prism_node: node)
                       when Prism::RescueModifierNode
                         Node.new(:rescue_mod, [wrap(node.expression), wrap(node.rescue_expression)], prism_node: node)
                       when Prism::LambdaNode
                         wrap_lambda(node)
                       when Prism::BlockNode
                         wrap_block(node)
                       when Prism::MatchLastLineNode
                         token(:match, node.unescaped, node)
                       when Prism::MatchWriteNode, Prism::MatchPredicateNode, Prism::ShareableConstantNode
                         wrap_generic(node)
                       else
                         wrap_generic(node)
                       end
      end

      private

      def wrap(node)
        result = build(node)
        result
      end

      def token(node_type, value, node = nil)
        Node.new(node_type, [], prism_node: node, value: value)
      end

      def message_token(text, node)
        token(:@ident, text.to_s, node)
      end

      def operator_token(text, node)
        token(:@op, text.to_s, node)
      end

      def wrap_program(node)
        Node.new(:program, [build_statements(node.statements)], prism_node: node)
      end

      def build_statements(statements_node)
        statements = statements_node ? statements_node.body.map { |stmt| wrap(stmt) } : []
        if statements.empty?
          return Node.new(:stmts_add, [Node.new(:stmts_new), Node.new(:void_stmt)], statements: [])
        end

        chain = Node.new(:stmts_new, [])
        accumulated = []
        statements.each do |statement|
          accumulated = accumulated + [statement]
          chain = Node.new(:stmts_add, [chain, statement], statements: accumulated)
        end
        chain
      end

      # ripper represents an empty body as stmts_add(stmts_new, void_stmt)
      def empty_statements
        Node.new(:stmts_add, [Node.new(:stmts_new), Node.new(:void_stmt)], statements: [])
      end

      def statements_wrapper(node, modifier: false)
        return empty_statements if node.nil?

        if modifier
          body = node.is_a?(Prism::StatementsNode) ? node.body : [node]
          body.empty? ? empty_statements : wrap(body.first)
        else
          build_statements(node.is_a?(Prism::StatementsNode) ? node : node)
        end
      end

      def wrap_bodystmt(begin_node_or_statements)
        statements = begin_node_or_statements
        rescue_clause = else_clause = ensure_clause = nil

        if statements.is_a?(Prism::BeginNode)
          rescue_clause = statements.rescue_clause
          else_clause = statements.else_clause
          ensure_clause = statements.ensure_clause
          statements = statements.statements
        end

        children = [build_statements(statements)]
        children << wrap(rescue_clause) if rescue_clause
        children << wrap(else_clause) if else_clause
        children << wrap(ensure_clause) if ensure_clause
        Node.new(:bodystmt, children)
      end

      def wrap_def(node)
        receiver = node.receiver
        params = wrap_parameters(node)
        body_node = node.body
        body =
          if body_node.is_a?(Prism::BeginNode)
            wrap_bodystmt(body_node)
          else
            wrap_bodystmt(body_node)
          end

        if receiver
          Node.new(:defs, [wrap(receiver), message_token(node.name, node), params, body], prism_node: node)
        else
          Node.new(:def, [message_token(node.name, node), params, body], prism_node: node)
        end
      end

      def wrap_parameters(node)
        parameters = node.respond_to?(:parameters) ? node.parameters : nil
        parenthesized = node.respond_to?(:lparen_loc) && !node.lparen_loc.nil?
        if parameters
          params = Node.new(:params, [], prism_node: parameters, line_number: parameters.location.start_line)
          params.instance_variable_set(:@parenthesized, parenthesized)
          params.instance_variable_set(:@has_parameters, true)
          parenthesized ? Node.new(:paren, [params], prism_node: parameters) : params
        else
          params = Node.new(:params, [], line_number: nil)
          params.instance_variable_set(:@parenthesized, parenthesized)
          params.instance_variable_set(:@has_parameters, false)
          parenthesized ? Node.new(:paren, [params], line_number: nil) : params
        end
      end

      def wrap_class(node)
        name = constant_name(node.constant_path, :const_ref)
        children = [name]
        children << wrap(node.superclass) if node.superclass
        children << wrap_bodystmt(node.body)
        Node.new(:class, children, prism_node: node)
      end

      def wrap_module(node)
        Node.new(:module, [constant_name(node.constant_path, :const_ref), wrap_bodystmt(node.body)], prism_node: node)
      end

      def constant_name(node, single_type)
        return CodeAnalyzer::Nil.new if node.nil?

        if node.is_a?(Prism::ConstantPathNode) && node.parent
          Node.new(single_type == :const_ref ? :const_path_ref : :const_path_ref,
                   [wrap(node.parent)], prism_node: node, value: node.name.to_s)
        elsif node.is_a?(Prism::ConstantPathNode)
          Node.new(:const_ref, [], prism_node: node, value: node.name.to_s)
        else
          Node.new(single_type, [], prism_node: node, value: node.respond_to?(:name) ? node.name.to_s : '')
        end
      end

      def wrap_constant_path(node)
        if node.parent
          Node.new(:const_path_ref, [wrap(node.parent)], prism_node: node, value: node.name.to_s)
        else
          Node.new(:top_const_ref, [], prism_node: node, value: node.name.to_s)
        end
      end

      def wrap_keyword_literal(node)
        value =
          case node
          when Prism::SelfNode then 'self'
          when Prism::TrueNode then 'true'
          when Prism::FalseNode then 'false'
          when Prism::NilNode then 'nil'
          end
        Node.new(:var_ref, [], prism_node: node, value: value)
      end

      def wrap_if(node)
        keyword = node.if_keyword_loc&.slice
        type =
          if keyword.nil?
            :ifop
          elsif keyword == 'elsif'
            :elsif
          elsif node.end_keyword_loc.nil?
            :if_mod
          else
            :if
          end

        body =
          if type == :if_mod || type == :ifop
            statements_wrapper(node.statements, modifier: true)
          else
            build_statements(node.statements)
          end

        children = [wrap(node.predicate), body]
        children << wrap(node.subsequent) if node.subsequent
        Node.new(type, children, prism_node: node)
      end

      def wrap_unless(node)
        type = node.end_keyword_loc.nil? ? :unless_mod : :unless
        body =
          if type == :unless_mod
            statements_wrapper(node.statements, modifier: true)
          else
            build_statements(node.statements)
          end
        children = [wrap(node.predicate), body]
        children << wrap(node.else_clause) if node.else_clause
        Node.new(type, children, prism_node: node)
      end

      def wrap_else(node)
        Node.new(:else, [build_statements(node.statements)], prism_node: node)
      end

      def wrap_case(node)
        children = []
        children << wrap(node.predicate) if node.respond_to?(:predicate) && node.predicate
        node.conditions.each { |condition| children << wrap(condition) }
        children << wrap(node.else_clause) if node.else_clause
        Node.new(:case, children, prism_node: node)
      end

      def wrap_when(node)
        children = node.conditions.map { |condition| wrap(condition) }
        children << build_statements(node.statements)
        children << wrap(node.subsequent) if node.respond_to?(:subsequent) && node.subsequent
        Node.new(node.is_a?(Prism::InNode) ? :in : :when, children, prism_node: node)
      end

      def wrap_while(node)
        keyword = node.keyword_loc&.slice
        modifier = node.respond_to?(:closing_loc) && node.closing_loc.nil?
        type =
          if keyword == 'while'
            modifier ? :while_mod : :while
          else
            modifier ? :until_mod : :until
          end
        body = build_statements(node.statements)
        Node.new(type, [wrap(node.predicate), body], prism_node: node)
      end

      def wrap_and_or(node)
        operator = operator_token(node.operator_loc&.slice.to_s, node)
        result = Node.new(:binary, [wrap(node.left), wrap(node.right)], prism_node: node)
        result.instance_variable_set(:@operator_token, operator)
        result
      end

      def wrap_call(node)
        if node.attribute_write?
          return wrap_attribute_write(node)
        end

        name = node.name
        return wrap_unary_call(node) if UNARY_OPERATORS.include?(name) && node.receiver && !node.arguments
        return wrap_binary_call(node) if BINARY_OPERATORS.include?(name) && node.receiver && argument_nodes(node).size == 1 && node.call_operator_loc.nil?
        return wrap_aref(node) if name == :[] && node.receiver

        wrap_regular_call(node)
      end

      def wrap_unary_call(node)
        operator = operator_token(node.message_loc&.slice.to_s, node)
        Node.new(:unary, [operator, wrap(node.receiver)], prism_node: node, line_number: node.receiver.location.start_line)
      end

      def wrap_binary_call(node)
        operator = operator_token(node.name.to_s, node)
        result = Node.new(:binary, [wrap(node.receiver), wrap(argument_nodes(node).first)], prism_node: node)
        result.instance_variable_set(:@operator_token, operator)
        result
      end

      def wrap_aref(node)
        args = build_args_node(argument_nodes(node), nil, node)
        Node.new(:aref, [wrap(node.receiver), args], prism_node: node, arguments: args.all)
      end

      def wrap_regular_call(node)
        args = argument_nodes(node)
        block_argument = node.block.is_a?(Prism::BlockArgumentNode) ? node.block : nil
        args_block = build_args_node(args, block_argument, node)
        parens = node.opening_loc && node.opening_loc.slice != '['

        base =
          if node.receiver
            Node.new(:call, [wrap(node.receiver), message_token(node.name, node)], prism_node: node)
          elsif parens
            Node.new(:fcall, [message_token(node.name, node)], prism_node: node)
          else
            Node.new(:vcall, [message_token(node.name, node)], prism_node: node)
          end

        layer =
          if !args.empty? || block_argument
            if parens
              Node.new(:method_add_arg, [base, Node.new(:arg_paren, [args_block])], prism_node: node)
            elsif node.receiver
              Node.new(:command_call, [wrap(node.receiver), message_token(node.name, node), args_block], prism_node: node)
            else
              Node.new(:command, [message_token(node.name, node), args_block], prism_node: node)
            end
          elsif parens
            Node.new(:method_add_arg, [base, Node.new(:arg_paren, [args_block])], prism_node: node)
          end

        inner = layer || base
        if node.block.is_a?(Prism::BlockNode) || node.block.is_a?(Prism::LambdaNode)
          Node.new(:method_add_block, [inner, wrap(node.block)], prism_node: node)
        else
          inner
        end
      end

      def wrap_attribute_write(node)
        value_node = argument_nodes(node).last
        target =
          if node.name == :[]= && node.opening_loc&.slice == '['
            indexes = argument_nodes(node)[0..-2]
            args_block = build_args_node(indexes, nil, node)
            Node.new(:aref_field, [wrap(node.receiver), args_block], prism_node: node, arguments: args_block.all)
          else
            Node.new(:field, [wrap(node.receiver), message_token(node.message_loc.slice, node)], prism_node: node)
          end
        Node.new(:assign, [target, wrap(value_node)], prism_node: node)
      end

      def wrap_write(node)
        target = token(:var_field, node.name.to_s, node)
        Node.new(:assign, [target, wrap(node.value)], prism_node: node)
      end

      def wrap_operator_write(node)
        target = token(:var_field, node.name.to_s, node)
        operator = operator_token(node.binary_operator_loc.slice, node)
        Node.new(:opassign, [target, operator, wrap(node.value)], prism_node: node, line_number: node.binary_operator_loc.start_line)
      end

      def wrap_or_write(node, operator_text)
        target = token(:var_field, node.name.to_s, node)
        operator = operator_token(operator_text, node)
        Node.new(:opassign, [target, operator, wrap(node.value)], prism_node: node, line_number: node.operator_loc.start_line)
      end

      def wrap_call_operator_write(node)
        target = Node.new(:field, [wrap(node.receiver), message_token(node.message_loc.slice, node)], prism_node: node)
        operator = operator_token(node.binary_operator_loc.slice, node)
        Node.new(:opassign, [target, operator, wrap(node.value)], prism_node: node, line_number: node.binary_operator_loc.start_line)
      end

      def wrap_call_or_write(node, operator_text)
        target = Node.new(:field, [wrap(node.receiver), message_token(node.message_loc.slice, node)], prism_node: node)
        operator = operator_token(operator_text, node)
        Node.new(:opassign, [target, operator, wrap(node.value)], prism_node: node, line_number: node.operator_loc.start_line)
      end

      def wrap_index_operator_write(node)
        args_block = build_args_node(argument_nodes(node), nil, node)
        target = Node.new(:aref_field, [wrap(node.receiver), args_block], prism_node: node, arguments: args_block.all)
        operator = operator_token(node.binary_operator_loc.slice, node)
        Node.new(:opassign, [target, operator, wrap(node.value)], prism_node: node, line_number: node.binary_operator_loc.start_line)
      end

      def wrap_index_or_write(node, operator_text)
        args_block = build_args_node(argument_nodes(node), nil, node)
        target = Node.new(:aref_field, [wrap(node.receiver), args_block], prism_node: node, arguments: args_block.all)
        operator = operator_token(operator_text, node)
        Node.new(:opassign, [target, operator, wrap(node.value)], prism_node: node, line_number: node.operator_loc.start_line)
      end

      def wrap_multi_write(node)
        children = node.lefts.map { |target| wrap(target) }
        children << wrap(node.value) if node.value
        Node.new(:massign, children, prism_node: node)
      end

      def wrap_string(node)
        Node.new(:string_literal, [], prism_node: node)
      end

      def wrap_interpolated_string(node)
        children = embedded_children(node.parts)
        Node.new(:string_literal, children, prism_node: node)
      end

      def wrap_symbol(node)
        Node.new(:symbol_literal, [], prism_node: node, value: node.unescaped)
      end

      def wrap_interpolated_symbol(node)
        children = embedded_children(node.parts)
        Node.new(:dyna_symbol, children, prism_node: node)
      end

      def embedded_children(parts)
        parts.filter_map do |part|
          case part
          when Prism::EmbeddedStatementsNode
            build_statements(part.statements)
          when Prism::EmbeddedVariableNode
            wrap(part.variable)
          when Prism::StringNode
            nil
          end
        end
      end

      def wrap_numeric(node)
        node_type = TOKEN_TYPES.fetch(node.class) { :@int }
        token(node_type, node.respond_to?(:value) ? node.value.to_s : node.slice, node)
      end

      def wrap_interpolated_xstring(node)
        children = embedded_children(node.parts)
        Node.new(:xstring_literal, children, prism_node: node)
      end

      def wrap_interpolated_regexp(node)
        children = embedded_children(node.parts)
        Node.new(:regexp_literal, children, prism_node: node)
      end

      def wrap_range(node)
        type = node.operator_loc&.slice == '...' ? :dot3 : :dot2
        Node.new(type, [wrap(node.left), wrap(node.right)], prism_node: node)
      end

      def wrap_parentheses(node)
        body = node.body
        content =
          if body.is_a?(Prism::StatementsNode)
            build_statements(body)
          else
            wrap(body)
          end
        Node.new(:paren, [content], prism_node: node, line_number: content.line_number)
      end

      def wrap_array(node)
        Node.new(:array, node.elements.map { |element| wrap(element) }, prism_node: node)
      end

      def wrap_hash(node, type)
        pairs = node.elements.map { |element| wrap(element) }
        result = Node.new(type, pairs, prism_node: node)
        result.instance_variable_set(:@hash_pairs, pairs)
        result
      end

      def wrap_assoc(node)
        key =
          if node.key.is_a?(Prism::SymbolNode) && node.key.opening_loc.nil?
            Node.new(:@label, [], prism_node: node.key, value: node.key.unescaped)
          else
            wrap(node.key)
          end
        children = [key]
        children << wrap(node.value) if node.value
        result = Node.new(:assoc_new, children, prism_node: node, line_number: node.key.location.start_line)
        key_string = node.key.is_a?(Prism::SymbolNode) ? node.key.unescaped : key.to_s
        result.instance_variable_set(:@key, key_string)
        result.instance_variable_set(:@value_node, node.value)
        result.instance_variable_set(:@value, if node.value.nil? || node.value.is_a?(Prism::ImplicitNode)
                                              nil
                                            elsif node.value.is_a?(Prism::ArrayNode)
                                              wrap(node.value)
                                            else
                                              wrap(node.value).to_s
                                            end)
        result
      end

      def wrap_assoc_splat(node)
        Node.new(:assoc_splat, [wrap(node.value)], prism_node: node)
      end

      def wrap_alias(node)
        Node.new(:alias, [wrap(node.new_name), wrap(node.old_name)], prism_node: node,
                 line_number: node.new_name.location.start_line)
      end

      def wrap_begin(node)
        if node.rescue_clause || node.else_clause || node.ensure_clause
          Node.new(:begin, [wrap_bodystmt(node)], prism_node: node)
        else
          Node.new(:begin, [wrap_bodystmt(node)], prism_node: node)
        end
      end

      def wrap_rescue(node)
        exceptions = node.exceptions.map { |exception| wrap(exception) }
        children = []
        children << wrap(node.reference) if node.reference
        children << build_statements(node.statements) if node.statements
        children << wrap(node.subsequent) if node.subsequent
        result = Node.new(:rescue, children, prism_node: node)
        result.instance_variable_set(:@exception_classes, exceptions)
        result.instance_variable_set(:@exception_variable, node.reference ? wrap(node.reference) : nil)
        result
      end

      def wrap_lambda(node)
        params = node.respond_to?(:parameters) && node.parameters ? wrap_parameters_for_block(node.parameters) : nil
        body = wrap_bodystmt(node.body)
        children = []
        children << params if params
        children << body
        Node.new(:lambda, children, prism_node: node)
      end

      def wrap_block(node)
        type = node.opening_loc&.slice == '{' ? :brace_block : :do_block
        children = []
        params = node.parameters
        unless params.nil?
          params_wrapper = wrap_parameters_for_block(params)
          children << Node.new(:block_var, [params_wrapper], prism_node: params) if params_wrapper
        end
        body =
          if type == :brace_block
            build_statements(node.body)
          else
            wrap_bodystmt(node.body)
          end
        children << body
        Node.new(type, children, prism_node: node)
      end

      def wrap_parameters_for_block(params)
        return nil if params.is_a?(Prism::ItParametersNode) || params.is_a?(Prism::NumberedParametersNode)

        Node.new(:params, [], prism_node: params, line_number: params.location.start_line)
      end

      def wrap_generic(node)
        type = node.class.name.split('::').last.gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase.to_sym
        children = node.compact_child_nodes.map { |child| wrap(child) }
        Node.new(type, children, prism_node: node)
      end

      def build_optional_args(arguments)
        return [] unless arguments

        [build_args_node(argument_nodes(arguments), nil, arguments)]
      end

      def argument_nodes(node)
        return [] unless node.respond_to?(:arguments)

        args = node.arguments
        args = args.arguments if args.respond_to?(:arguments) && !args.is_a?(Array)
        args || []
      end

      def build_args_node(args, block_argument, _node)
        wrappers = args.map { |arg| wrap_arg(arg) }
        chain = Node.new(:args_new, [])
        segments = []
        args.each_with_index do |arg, index|
          if arg.is_a?(Prism::SplatNode)
            chain = Node.new(:args_add_star, [chain, wrap(arg.expression)], arguments: [wrappers[index]])
          else
            chain = Node.new(:args_add, [chain, wrappers[index]], arguments: [wrappers[index]])
          end
          segments << chain
        end

        block_wrapper = block_argument&.expression ? wrap(block_argument.expression) : nil
        children = [chain]
        children << block_wrapper if block_wrapper

        all_arguments =
          if args.empty? && block_wrapper
            [block_wrapper]
          else
            wrappers
          end

        Node.new(:args_add_block, children, arguments: all_arguments)
      end

      def wrap_arg(arg)
        case arg
        when Prism::SplatNode
          wrap(arg.expression)
        when Prism::BlockArgumentNode
          arg.expression ? wrap(arg.expression) : CodeAnalyzer::Nil.new
        else
          wrap(arg)
        end
      end
    end
  end
end

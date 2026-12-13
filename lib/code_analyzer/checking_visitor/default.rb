# frozen_string_literal: true

module CodeAnalyzer::CheckingVisitor
  # This is the default checking visitor to check ruby nodes.
  class Default < Base
    def initialize(options = {})
      super
      @checks = {}
      @checkers.each do |checker|
        checker.interesting_nodes.each do |node|
          @checks[node] ||= []
          @checks[node] << checker
          @checks[node].uniq!
        end
      end
    end

    # check the ruby nodes for the ruby file.
    #
    # @param [String] filename is the filename of ruby code.
    # @param [String] content is the content of ruby file.
    def check(filename, content)
      node = parse(filename, content)
      node.file = filename
      check_node(node)
    end

    # trigger all after_check callbacks defined in all checkers.
    def after_check
      @checkers.each do |checker|
        after_check_callbacks = checker.class.get_callbacks(:after_check)
        after_check_callbacks.each { |block| checker.instance_exec &block }
      end
    end

    # parse ruby code.
    #
    # @param [String] filename is the filename of ruby code.
    # @param [String] content is the content of ruby file.
    def parse(filename, content)
      CodeAnalyzer::Node.from_prism(Prism.parse(content).value)
    rescue Exception
      raise CodeAnalyzer::AnalyzerException.new("#{filename} looks like it's not a valid Ruby file.  Skipping...")
    end

    # recursively check ruby node.
    #
    # 1. it triggers the interesting checkers' start callbacks.
    # 2. recursively check the node children.
    # 3. it triggers the interesting checkers' end callbacks.
    def check_node(node)
      checkers = @checks[node.node_type]

      checkers.each { |checker| checker.node_start(node) if checker.parse_file?(node.file) } if checkers
      node.children.each do |child_node|
        # Prism leaves no node for an anonymous argument such as `b(*)` or `b(**)`.
        next if child_node.nil?

        child_node.file = node.file
        check_node(child_node)
      end

      checkers.each { |checker| checker.node_end(node) if checker.parse_file?(node.file) } if checkers
    end
  end
end

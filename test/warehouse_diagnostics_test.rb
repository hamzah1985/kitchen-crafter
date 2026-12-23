require 'minitest/autorun'
require 'ripper'

# Check the shipped Ruby inventory, including new files, so silent recovery
# cannot return unnoticed between Warehouse reviews. No parser gem is needed.
class WarehouseDiagnosticsTest < Minitest::Test
  def test_every_recovery_reports_or_returns_a_visible_validation_error
    root = File.expand_path('..', __dir__)
    files = [File.join(root, 'kitchen_crafter.rb')] +
      Dir[File.join(root, 'kitchen_crafter', '**', '*.rb')].reject do |path|
        path.tr('\\', '/') =~ %r{/(backups|test|KitchenCrafterData|_pre_K_backup_[^/]+)/} ||
          path =~ /HamzahPC|\.bak|_kc_viewer/
      end
    missing = []
    files.each do |path|
      ast = Ripper.sexp(File.read(path, encoding: 'UTF-8'))
      refute_nil ast, "Could not parse #{path}"
      visit(ast) do |node|
        body = node[0] == :rescue ? node[3] : node[2]
        tokens = body.to_a.flatten.grep(String)
        # Dialog/viewport validation is visible without console noise on each
        # unfinished keystroke. All other recovery must report or re-raise.
        signals = %w[log_error report_rescue swallow raise fail puts warn
                     messagebox beep execute_script onError error_response
                     status_text @error error]
        missing << "#{path}: #{tokens.take(8).join(' ')}" if (tokens & signals).empty?
      end
    end
    assert_empty missing, "Silent rescue paths:\n#{missing.join("\n")}"
  end

  private

  def visit(node, &block)
    return unless node.is_a?(Array)

    yield node if [:rescue, :rescue_mod].include?(node[0])
    node.each { |child| visit(child, &block) if child.is_a?(Array) }
  end
end

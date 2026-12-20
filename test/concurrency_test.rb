require 'minitest/autorun'
require 'tmpdir'
require 'timeout'

$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
require_relative '../lib/page_print'

class PagePrintConcurrencyTest < Minitest::Test
  def test_file_render_waits_for_an_in_memory_render_to_finish
    html = '<link rel="stylesheet" href="custom:style"><p>Hello</p>'
    entered = Queue.new
    release = Queue.new
    stylesheet = { content: 'body {}', mime_type: 'text/css' }

    Dir.mktmpdir do |dir|
      path = File.join(dir, 'output.pdf')
      Timeout.timeout(5) do
        first = Thread.new do
          PagePrint.render(html, resource_fetcher: ->(_) { entered << :first; release.pop; stylesheet })
        end
        assert_equal :first, entered.pop
        second = Thread.new do
          PagePrint.render_to_file(html, path, resource_fetcher: ->(_) { entered << :second; stylesheet })
        end
        # A delayed thread hasn't necessarily tried to acquire the lock yet.
        while second.alive? && entered.empty?
          break if second.stop? && second.backtrace_locations&.first&.base_label == 'synchronize'

          Thread.pass
        end
        assert_empty entered, 'The file render entered its fetcher before the first render finished'
        assert second.alive?, 'The file render finished instead of waiting for the lock'
        release << true
        assert first.value.start_with?('%PDF')
        assert second.value
        assert_equal :second, entered.pop
      ensure
        release << true
        first&.join(1)
        second&.join(1)
      end
    end
  end

  def test_resource_fetcher_can_render_on_the_same_thread
    html = '<link rel="stylesheet" href="custom:style"><p>Hello</p>'
    nested = nil
    fetcher = lambda do |_|
      nested = PagePrint.render('<p>Nested</p>')
      { content: 'body {}', mime_type: 'text/css' }
    end

    Dir.mktmpdir do |dir|
      path = File.join(dir, 'output.pdf')
      Timeout.timeout(5) { assert PagePrint.render_to_file(html, path, resource_fetcher: fetcher) }
      assert nested.start_with?('%PDF')
    end
  end

  def test_concurrent_renders
    thread_count = 4
    iterations = Integer(ENV.fetch('PAGE_PRINT_CONCURRENCY_ITERATIONS', '2'))

    threads = thread_count.times.map do |thread_index|
      Thread.new do
        iterations.times do |iteration|
          render_concurrently(thread_index, iteration)
        end
      end
    end

    assert_equal [iterations] * thread_count, threads.map(&:value)
  end

  private
    def render_concurrently(thread_index, iteration)
      asset_url = "custom:style-#{thread_index}-#{iteration}"
      fetched_urls = []
      html = %(<html><head><link rel="stylesheet" href="#{asset_url}"></head><body><h1>Hello</h1></body></html>)
      options = {
        resource_fetcher: lambda { |url|
          fetched_urls << url
          { content: 'body { color: navy; }', mime_type: 'text/css' }
        }
      }

      pdf = PagePrint.render(html, **options)
      raise 'invalid streamed PDF' unless pdf.start_with?('%PDF')

      Dir.mktmpdir do |dir|
        path = File.join(dir, 'output.pdf')
        PagePrint.render_to_file(html, path, **options)
        raise 'invalid file PDF' unless File.binread(path, 4) == '%PDF'
      end

      raise "resource fetch mismatch: #{fetched_urls.inspect}" unless fetched_urls == [asset_url, asset_url]
    end
end

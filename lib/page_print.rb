require 'monitor'
require 'page_print/version'
require_relative 'page_print/page_print'
require 'page_print/rails_resource_fetcher'

module PagePrint
  # PlutoBook shares native font state across documents, including during cleanup.
  module SerializedRendering
    # Use a reentrant lock because resource fetchers may render nested documents.
    LOCK = Monitor.new

    def render(...)
      LOCK.synchronize { super(...) }
    end

    def render_to_file(...)
      LOCK.synchronize { super(...) }
    end
  end
  private_constant :SerializedRendering

  class << self
    prepend SerializedRendering

    attr_accessor :resource_fetcher
    attr_writer :base_url

    def base_url
      Thread.current[:page_print_base_url] || @base_url
    end

    def configure
      yield self
    end

    def with_base_url(base_url)
      previous_base_url = Thread.current[:page_print_base_url]
      Thread.current[:page_print_base_url] = base_url
      yield
    ensure
      Thread.current[:page_print_base_url] = previous_base_url
    end
  end
end

require 'page_print/railtie' if defined?(Rails::Railtie)

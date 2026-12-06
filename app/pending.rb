# frozen_string_literal: true

module Frijolero
  # "Varios cambios": the saves of a person wait in the clone, uncommitted, and "Guardar todo"
  # makes one commit and one push of them (Pending). The bar is in the top bar of every page.
  # Reopens App.
  class App
    # A plain path of this ledger: one slash first, so the redirect stays on this host.
    PENDING_BACK = %r{\A/(?![/\\])[^\\[:cntrl:]]*\z}

    # A pull, after a commit of the held saves: git refuses to pull over uncommitted changes.
    # The job's first step, and Actualizar.
    def self.pull(repo = self.repo)
      Ledger.lock do
        Pending.flush(repo)
        repo.pull
      end
    end

    helpers do
      # The end of a save of a person: a commit and a push or, in "Varios cambios", one more
      # line in the list. Under the ledger's lock.
      def commit(message)
        return self.class.repo.commit_and_push(message) unless Pending.on?

        Pending.add(message)
      end

      # This page as a plain path, for the `back` of the bar's forms, without the answer
      # of an earlier one.
      def pending_here
        query = Rack::Utils.build_nested_query(request.GET.except('pending'))
        query.empty? ? request.path_info : "#{request.path_info}?#{query}"
      end

      # The page that sent the form, with what happened for its bar. Nothing but a plain
      # path is honoured.
      def pending_back(result = nil)
        back = params[:back].to_s.match?(PENDING_BACK) ? params[:back] : '/'
        return back unless result

        "#{back}#{back.include?('?') ? '&' : '?'}pending=#{Rack::Utils.escape(result)}"
      end

      # The button that turns the mode on, for the pages with an edit dialog.
      def pending_switch
        return '' if Pending.on?

        <<~HTML
          <form method="post" action="#{h(ledger_path('/pending'))}">
            <input type="hidden" name="back" value="#{h(pending_here)}">
            <button type="submit">Varios cambios</button>
          </form>
        HTML
      end
    end

    post '/pending' do
      Ledger.lock { Pending.start }
      redirect pending_back, 303
    end

    # One commit of the held saves, then the pull and the push. When git fails, the commit
    # stays local and the mode stays on, so the bar can try again.
    post '/pending/save' do
      Ledger.lock do
        Pending.flush(self.class.repo)
        self.class.repo.sync
        Pending.stop
      end
      redirect pending_back('ok'), 303
    rescue LedgerRepo::Error => e
      redirect pending_back(e.message), 303
    end

    post '/pending/discard' do
      Ledger.lock do
        self.class.repo.discard if Pending.on?
        Pending.stop
      end
      redirect pending_back, 303
    end
  end
end

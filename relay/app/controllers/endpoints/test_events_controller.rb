module Endpoints
  # Makes Moyasar send a sandbox event (payment_paid, payment_failed or payment_refunded).
  class TestEventsController < BaseController
    def create
      kind = params.require(:kind)
      payment = Moyasar::TestEvent.new(@endpoint.moyasar_client).trigger(kind)
      back(notice: "Sandbox payment #{payment['id']} is #{payment['status']}. Moyasar now sends #{kind}.")
    rescue ArgumentError, Moyasar::Client::Error => e
      back(alert: e.message)
    end
  end
end

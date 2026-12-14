# Resend (resend.com) sends production mail over HTTPS when RESEND_API_KEY is set; see
# config/environments/production.rb. Use a sending-only key restricted to the sending domain.
Resend.api_key = ENV["RESEND_API_KEY"] if ENV["RESEND_API_KEY"].present?

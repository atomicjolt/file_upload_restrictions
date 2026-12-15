module FileUploadRestrictions
  module FilesControllerOverrides
    extend ActiveSupport::Concern

    DEFAULT_FILE_TYPE_ERROR_MESSAGE = "File type not allowed.".freeze

    def api_create
      plugin = Canvas::Plugin.find(:file_upload_restrictions)
      return super unless plugin&.enabled? && plugin.settings[:enable_file_types] == "true"

      # Let core Canvas handle missing/invalid policies (it responds 400).
      policy, attachment = Attachment.decode_policy(params[:Policy], params[:Signature])
      return super unless policy && attachment

      # Mirror core's lookup: some upload flows (e.g. quiz submission files)
      # send the file as `file` rather than `attachment[uploaded_data]`.
      uploaded_data = params[:file] || (params[:attachment] && params[:attachment][:uploaded_data])
      return super unless uploaded_data.respond_to?(:original_filename)

      extension = File.extname(uploaded_data.original_filename.to_s).delete_prefix(".").downcase
      unless Account::Settings.file_type_restrictions.include?(extension)
        not_allowed = plugin.settings[:file_type_error_message].presence || DEFAULT_FILE_TYPE_ERROR_MESSAGE
        render status: :unsupported_media_type, json: {
          aj_message: not_allowed,
          message: not_allowed
        }
        return
      end

      size_limit = max_file_size_for(attachment.context)
      if size_limit && (size_limit * 1024 * 1024) <= uploaded_data.size
        message = "File size is larger than allowed maximum of #{size_limit} MB"
        render status: :payload_too_large, json: {
          message: message,
          aj_message: message
        }
        return
      end

      super
    end

    private

    # Returns the max file size (in MB) configured on the account that owns the
    # upload's context, or nil when no limit applies.
    def max_file_size_for(context)
      account = upload_restriction_account(context)
      return nil unless account.respond_to?(:max_file_size)

      account.max_file_size&.dig(:value).presence&.to_f
    end

    # Resolves the Account for an attachment context. Not every context has an
    # `account` method (e.g. Quizzes::QuizSubmission, Assignment), so walk up
    # through `context` until we find one that does.
    def upload_restriction_account(context)
      3.times do
        return nil if context.nil?
        return context if context.is_a?(::Account)
        return context.account if context.respond_to?(:account)
        return nil unless context.respond_to?(:context)

        context = context.context
      end
      nil
    end
  end
end

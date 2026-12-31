require 'presenters/user'
require 'presenters/show'
require 'presenters/schedule'

module Presenters
  class UserAll
    def initialize(user:, config:, shows:, schedule_presenter:, today:)
      @user = user
      @config = config
      @shows = shows
      @schedule_presenter = schedule_presenter
      @today = today
    end

    def to_h
      schedule_hash = (@schedule_presenter || Presenters::Schedule.new({})).to_h

      {
        user: Presenters::User.new(@user).to_h,
        config: @config || {},
        today: @today,
        tonight: schedule_hash[@today] || [],
        shows: (@shows || []).map { |show| Presenters::Show.new(show).to_h },
        schedule: schedule_hash
      }
    end
  end
end

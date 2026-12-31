require 'clock'
require 'services/user_config'
require 'services/schedule'

module Services
  class User
    def self.create(params)
      return nil if ::User.find(name: params[:name])
      ::User.create(
        name: params[:name],
        config: {}.to_json,
        schedule: {}.to_json
      )
    end

    def self.destroy(name)
      user = ::User.find(name: name)
      return false unless user
      user.destroy
      true
    end

    def self.all_data(name)
      user = ::User.find(name: name)
      return nil unless user

      {
        user: user,
        config: Services::UserConfig.get_for_user(user),
        shows: user.shows,
        schedule_presenter: Services::Schedule.get_for_user(user),
        today: Clock.today.strftime('%A')
      }
    end
  end
end

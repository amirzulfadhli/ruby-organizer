require "fileutils"

module FailOrganizerMove
  def mv(*args, **kwargs)
    @move_count ||= 0
    @move_count  += 1

    # if @move_count == 2
    #   raise Errno::EACCES, "Simulated move failure"
    # end

    failed_moves = ENV.fetch("FAIL_MOVES", "2").split(",").map(&:to_i)

    if failed_moves.include?(@move_count)
      raise Errno::EACCES, "Simulated move failure"
    end

    super
  end
end

FileUtils.singleton_class.prepend(FailOrganizerMove)
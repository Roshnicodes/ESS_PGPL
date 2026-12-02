# Decides which month an employee may raise a Local Mileage claim for, and how long
# a claim for a month may still be SENT.
#
# Rule (cutoff day C, default 5, editable by PD HR globally or per employee):
#   on or before day C of a month -> previous month is still shown (late claims allowed)
#   after day C                   -> current month is shown
#
# e.g. C = 5:  03-Nov -> Oct-2026,  06-Nov -> Nov-2026
#
# The same day closes the month for good: a claim of month M must reach L1 on or
# before day C of the next month. An October claim saved but never sent is therefore
# dead from 06-Nov (C = 5) – the employee is told so instead of silently failing.
#
# Late months: PD HR may re-open past months for everyone till a date (Masters → Local Claim Cutoff Day,
# AppSetting LOCAL_OPEN_MONTHS = "2026-10,2026-11", LOCAL_OPEN_UNTIL = "2026-12-15"). Till then those
# months can be filled and sent as well, and the employee picks the month on the form.
class LocalMileagePeriod
  OPEN_MONTHS_KEY = "LOCAL_OPEN_MONTHS".freeze
  OPEN_UNTIL_KEY  = "LOCAL_OPEN_UNTIL".freeze

  attr_reader :user, :today

  # month: a month the employee picked ("2026-10" / a Date) – used only if it is one of the open months
  def initialize(user, today: Date.current, month: nil)
    @user  = user
    @today = today
    @requested = self.class.parse_month(month)
  end

  def self.parse_month(value)
    return value.to_date.beginning_of_month if value.respond_to?(:to_date) && !value.is_a?(String)
    Date.strptime(value.to_s, "%Y-%m") if value.present?
  rescue ArgumentError, Date::Error
    nil
  end

  # Months PD HR re-opened (only while the "open till" date has not passed)
  def self.reopened_months(today = Date.current)
    till = (Date.parse(AppSetting.get(OPEN_UNTIL_KEY).to_s) rescue nil)
    return [] if till.nil? || today > till
    AppSetting.get(OPEN_MONTHS_KEY).to_s.split(",").filter_map { |m| parse_month(m.strip) }.uniq.sort
  end

  def self.reopened_till
    Date.parse(AppSetting.get(OPEN_UNTIL_KEY).to_s)
  rescue ArgumentError, TypeError, Date::Error
    nil
  end

  def reopened_months = @reopened_months ||= self.class.reopened_months(today)

  # every month the employee may claim today: the normal one + re-opened ones (newest first)
  def open_months = ([ default_month ] + reopened_months).uniq.sort.reverse

  def cutoff_day
    @cutoff_day ||= ClaimCutoffRule.cutoff_day_for(user)
  end

  # the month from the cutoff rule
  def default_month
    today.day > cutoff_day ? today.beginning_of_month : today.prev_month.beginning_of_month
  end

  # the month being claimed: the one picked (if open) or the normal one
  def month
    @requested && open_months.include?(@requested) ? @requested : default_month
  end

  def from_date = month
  def to_date   = month.end_of_month
  def label     = month.strftime("%b-%Y")

  # Last date on which a claim for `claim_month` may be sent for approval:
  # the cutoff day of the following month (clamped, so day 31 never overflows).
  def deadline_for(claim_month)
    nxt = claim_month.to_date.beginning_of_month.next_month
    nxt + [ cutoff_day, nxt.end_of_month.day ].min - 1
  end

  # True once that month can no longer be sent (a month PD HR re-opened stays open till its date).
  def closed?(claim_month)
    return false if reopened_months.include?(claim_month.to_date.beginning_of_month)
    today > deadline_for(claim_month)
  end

  # Last date to send: the normal deadline, or the re-open date when that is later
  def send_by(claim_month)
    normal = deadline_for(claim_month)
    reopened_months.include?(claim_month.to_date.beginning_of_month) ? [ normal, self.class.reopened_till ].compact.max : normal
  end

  # Message shown on the form and returned as a validation error.
  def closed_message(claim_month)
    "Local mileage for #{claim_month.to_date.strftime('%b-%Y')} can no longer be filled or sent – " \
    "the last date was #{deadline_for(claim_month).strftime('%d/%m/%Y')} (cutoff day #{cutoff_day} of the next month). " \
    "Please contact PD HR."
  end

  def already_claimed?
    return @already_claimed if defined?(@already_claimed)
    @already_claimed = user.tours.type_local.live.exists?(claim_month: month)
  end
end

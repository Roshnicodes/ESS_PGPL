# PD HR: Local mileage cutoff day – for all employees or employee-wise.
class Masters::ClaimCutoffRulesController < ApplicationController
  load_and_authorize_resource

  def index
    @global    = ClaimCutoffRule.global
    @overrides = ClaimCutoffRule.overrides.includes(:user, :updated_by).joins(:user).order("users.name")
    @logs      = ActivityLog.where(trackable_type: "ClaimCutoffRule").includes(:actor, :trackable).recent.limit(20)
  end

  # Re-open past months for Local Mileage (for everyone) till a date; untick all / clear the date to close them.
  def reopen
    months = Array(params[:months]).filter_map { |m| LocalMileagePeriod.parse_month(m) }.uniq.sort
    till = (Date.parse(params[:open_until].to_s) rescue nil)
    if months.any? && (till.nil? || till < Date.current)
      return redirect_to(masters_claim_cutoff_rules_path, alert: "Give an 'open till' date from today onwards.")
    end
    AppSetting.set!(LocalMileagePeriod::OPEN_MONTHS_KEY, months.map { _1.strftime("%Y-%m") }.join(","), by: current_user)
    AppSetting.set!(LocalMileagePeriod::OPEN_UNTIL_KEY, (months.any? ? till.iso8601 : nil), by: current_user)
    current_user.log_activity!(:local_months_reopened, details: { months: months.map { _1.strftime("%b-%Y") }, till: till&.iso8601 })
    redirect_to masters_claim_cutoff_rules_path,
      notice: months.any? ? "Local mileage open for #{months.map { _1.strftime('%b-%Y') }.join(', ')} till #{till.strftime('%d/%m/%Y')}." : "Late months closed."
  end

  def new
    @claim_cutoff_rule.cutoff_day = ClaimCutoffRule.global&.cutoff_day || ClaimCutoffRule::DEFAULT_DAY
  end

  def edit; end

  def create
    @claim_cutoff_rule.updated_by = current_user
    if @claim_cutoff_rule.save
      redirect_to masters_claim_cutoff_rules_path, notice: "Cutoff rule saved."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    if @claim_cutoff_rule.update(claim_cutoff_rule_params.merge(updated_by: current_user))
      redirect_to masters_claim_cutoff_rules_path, notice: "Cutoff rule updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    if @claim_cutoff_rule.global?
      redirect_to masters_claim_cutoff_rules_path, alert: "The all-employee rule cannot be removed, only changed."
    else
      # `delete`, not `destroy`: the change history (append-only activity_logs)
      # must survive, and Auditable's restrict callback would block a destroy.
      ClaimCutoffRule.transaction do
        @claim_cutoff_rule.log_activity!(:cutoff_removed, details: { scope: @claim_cutoff_rule.user.emp_code, day: @claim_cutoff_rule.cutoff_day })
        @claim_cutoff_rule.delete
      end
      redirect_to masters_claim_cutoff_rules_path, notice: "Employee override removed; all-employee rule applies."
    end
  end

  private

  def claim_cutoff_rule_params
    params.require(:claim_cutoff_rule).permit(:user_id, :cutoff_day, :remark)
  end
end

"""Reproducible analysis using the cleaned India AI Open challenge data."""
from pathlib import Path
import json
import math
import numpy as np
import pandas as pd
from scipy import stats

ROOT = Path(__file__).resolve().parents[1]
RAW, PROCESSED, OUT = ROOT/"data/raw", ROOT/"data/processed", ROOT/"outputs"
DASH = ROOT/"dashboard/data"
START, LAUNCH, END = map(pd.Timestamp, ["2026-08-03", "2026-09-28", "2026-11-23"])
GROUPS = ["control", "free_delivery"]
SEED = 42
for path in (OUT, DASH):
    path.mkdir(parents=True, exist_ok=True)


def write(df, name):
    df.to_csv(OUT/f"{name}.csv", index=False)
    return df


def ratio(a, b):
    return float(a / b) if b else np.nan


def prepare():
    """Use a narrow, columnar dataset to prevent dashboard memory overhead."""
    cols = ["order_id","customer_id","store_id","city","created_at_ist","order_date",
            "hour","hour_band","week_number","gmv","discount","delivery_fee",
            "refund_amount","net_gmv","promised_minutes","delivered_minutes","promo_code"]
    o = pd.read_csv(PROCESSED/"cleaned_delivered_orders.csv", usecols=cols,
                    parse_dates=["order_date","created_at_ist"])
    a = pd.read_csv(RAW/"experiment_assignment.csv", parse_dates=["assigned_at"])
    c = pd.read_csv(RAW/"customers.csv", parse_dates=["signup_date"])
    s = pd.read_csv(RAW/"stores.csv")
    r = pd.read_csv(RAW/"cost_rider_by_hour.csv")
    cost = json.loads((RAW/"cost_sheet.json").read_text())
    assert a.customer_id.is_unique and c.customer_id.is_unique and s.store_id.is_unique
    assert set(a.experiment_group) == set(GROUPS)
    users = a.merge(c, on="customer_id", validate="one_to_one")
    assert len(users) == len(a) == len(c) and o.order_id.is_unique
    o = o.merge(a[["customer_id","experiment_group"]], on="customer_id", how="left", validate="many_to_one")
    o = o.merge(r, on="hour", how="left", validate="many_to_one").rename(columns={"rider_cost_per_order":"rider_cost"})
    assert o[["experiment_group","rider_cost"]].notna().all().all()
    o["packaging_cost"] = cost["packaging_cost_per_order"]
    o["net_revenue"] = (o.gmv-o.discount)*cost["gross_margin_on_goods"]+o.delivery_fee
    o["total_variable_cost"] = o.rider_cost+o.packaging_cost
    o["variable_contribution"] = o.net_revenue-o.total_variable_cost
    o["on_time"] = o.delivered_minutes.le(o.promised_minutes)
    o["is_post_launch"] = o.created_at_ist.ge(LAUNCH)
    o["is_refunded"] = o.refund_amount.gt(0)
    assert o.created_at_ist.between(START, END, inclusive="left").all()
    assert np.allclose(o.net_gmv, o.gmv-o.refund_amount, atol=0.01)
    enabled = s.loc[s.night_enabled.astype(str).str.lower().eq("true"), ["store_id","city"]]
    nights = enabled.merge(pd.DataFrame({"operating_date":pd.date_range(LAUNCH, END-pd.Timedelta(days=1))}), how="cross")
    nights["week_number"] = ((nights.operating_date-START).dt.days//7+1)
    nights["hour_band"] = "Night"
    nights["fixed_store_cost"] = cost["night_store_cost_per_store_per_night_inr"]
    assert len(nights) == 896 and nights.fixed_store_cost.sum() == 2060800
    post_night = o[o.is_post_launch & o.hour_band.eq("Night")]
    sn = post_night.groupby(["store_id","order_date"],as_index=False).agg(
        night_orders=("order_id","size"),net_revenue=("net_revenue","sum"),
        variable_cost=("total_variable_cost","sum"),variable_contribution=("variable_contribution","sum"))
    nights = nights.merge(sn,left_on=["store_id","operating_date"],right_on=["store_id","order_date"],how="left",validate="one_to_one").drop(columns="order_date")
    fields=["night_orders","net_revenue","variable_cost","variable_contribution"]
    nights[fields] = nights[fields].fillna(0)
    nights["night_orders"] = nights.night_orders.astype(int)
    nights["unallocated_fixed_cost"] = nights.fixed_store_cost.where(nights.night_orders.eq(0),0)
    nights["final_contribution"] = nights.variable_contribution-nights.fixed_store_cost
    assert int(nights.night_orders.sum()) == len(post_night)
    assert np.isclose(nights.variable_contribution.sum(),post_night.variable_contribution.sum())
    # Categoricals keep a narrow cached dashboard dataset in memory.
    for x in ["city","store_id","hour_band","experiment_group","promo_code"]:
        o[x] = o[x].astype("category")
    o.to_parquet(DASH/"orders.parquet",index=False)
    nights.to_parquet(DASH/"store_nights.parquet",index=False)
    users.to_parquet(DASH/"assigned_users.parquet",index=False)
    write(nights,"store_night_economics")
    return o,nights,users,cost


def summarize(frame, keys, nights=None):
    g = frame.groupby(keys,observed=True,as_index=False).agg(
        total_orders=("order_id","size"),gross_gmv=("gmv","sum"),
        refunds=("refund_amount","sum"),net_gmv=("net_gmv","sum"),
        net_revenue=("net_revenue","sum"),rider_cost=("rider_cost","sum"),
        packaging_cost=("packaging_cost","sum"),variable_cost=("total_variable_cost","sum"),
        variable_contribution=("variable_contribution","sum"),
        on_time_orders=("on_time","sum"),unique_customers=("customer_id","nunique"))
    if nights is None:
        g["fixed_cost"] = 0.0
    else:
        f=nights.groupby(keys,observed=True,as_index=False).fixed_store_cost.sum().rename(columns={"fixed_store_cost":"fixed_cost"})
        g=g.merge(f,on=keys,how="outer")
        g["fixed_cost"]=g.fixed_cost.fillna(0)
        numeric=g.select_dtypes("number").columns
        g[numeric]=g[numeric].fillna(0)
    g["contribution"]=g.variable_contribution-g.fixed_cost
    denominator=g.total_orders.replace(0,np.nan)
    g["aov"]=g.gross_gmv/denominator
    g["on_time_pct"]=100*g.on_time_orders/denominator
    g["contribution_per_order"]=g.contribution/denominator
    g["refund_rate_pct"]=100*g.refunds/g.gross_gmv.replace(0,np.nan)
    return g


def business(o,nights,users):
    post=o[o.is_post_launch]
    night=post[post.hour_band.eq("Night")]
    day=post[post.hour_band.eq("Day")]
    band=write(summarize(post,["hour_band"],nights),"day_night_profitability")
    city=write(summarize(post,["city"],nights).sort_values("net_gmv",ascending=False).assign(rank=lambda d:d.net_gmv.rank(method="dense",ascending=False).astype(int)),"city_gmv")
    cityband=write(summarize(post,["city","hour_band"],nights).sort_values(["hour_band","contribution_per_order"]),"city_band_profitability")
    citynight=cityband[cityband.hour_band.eq("Night")].copy()
    citynight["loss_rank"]=citynight.contribution_per_order.rank(method="dense").astype(int)
    write(citynight,"night_city_profitability")
    hourly=write(summarize(post,["hour","hour_band"]),"hourly_variable_economics")
    store=nights.groupby(["city","store_id"],as_index=False).agg(
        store_nights=("operating_date","size"),orders=("night_orders","sum"),
        variable_contribution=("variable_contribution","sum"),fixed_cost=("fixed_store_cost","sum"),
        final_contribution=("final_contribution","sum"),idle_cost=("unallocated_fixed_cost","sum"),
        profitable_nights=("final_contribution",lambda s:int((s>0).sum())))
    store["contribution_per_order"]=store.final_contribution/store.orders.replace(0,np.nan)
    store["average_orders_per_night"]=store.orders/store.store_nights
    store["variable_contribution_per_order"]=store.variable_contribution/store.orders.replace(0,np.nan)
    store["break_even_orders"]=np.ceil((store.fixed_cost/store.store_nights)/store.variable_contribution_per_order.where(store.variable_contribution_per_order>0))
    write(store.sort_values("final_contribution"),"store_profitability")
    counts=night.groupby("customer_id").size()
    exp=users[["customer_id","experiment_group"]].merge(counts.rename("orders"),left_on="customer_id",right_index=True,how="left").fillna({"orders":0})
    group=exp.groupby("experiment_group").orders.agg(["size","sum","mean"])
    lift=100*(group.loc["free_delivery","mean"]/group.loc["control","mean"]-1)
    audit=pd.read_csv(OUT/"data_quality_audit.csv").set_index("issue").rows_affected
    answers=[]
    def add(q,metric,segment,value,unit): answers.append(dict(question=q,metric=metric,segment=segment,value=float(value),unit=unit))
    add(1,"Delivered orders","All weeks",len(o),"orders")
    for row in city.itertuples(): add(2,"Net GMV",f"{row.rank}. {row.city}",row.net_gmv,"INR")
    add(3,"Night order share","Post-launch",100*len(night)/len(post),"%")
    for row in band.itertuples():
        add(4,"Average order value",row.hour_band,row.aov,"INR")
        add(5,"On-time delivery",row.hour_band,row.on_time_pct,"%")
        add(6,"Contribution per order",row.hour_band,row.contribution_per_order,"INR")
        add(9,"Refund rate",row.hour_band,row.refund_rate_pct,"%")
    worst=citynight.sort_values("contribution_per_order").iloc[0]
    add(7,"Lowest night contribution per order",str(worst.city),worst.contribution_per_order,"INR")
    add(8,"Night repeat rate","Night customers",100*counts.ge(2).mean(),"%")
    add(10,"Duplicates removed","Raw exact + normalized",audit["Exact duplicates"]+audit["Disguised duplicates"],"rows")
    add(11,"Raw UTC timestamp rows","All raw records",audit["Mixed UTC and IST timestamps"],"rows")
    for name,row in group.iterrows(): add(12,"Night orders per assigned user",name,row["mean"],"orders/user")
    add(12,"Relative lift","Free delivery vs control",lift,"%")
    ans=write(pd.DataFrame(answers).sort_values("question",kind="stable"),"answer_table")
    check=pd.DataFrame([
        ["Unique delivered grain",len(o),o.order_id.nunique()],
        ["Store-nights",896,len(nights)],
        ["Fixed costs",2060800,nights.fixed_store_cost.sum()],
        ["Night orders across store schedule",len(night),nights.night_orders.sum()],
        ["Night variable contribution",night.variable_contribution.sum(),nights.variable_contribution.sum()],
        ["Net GMV",post.gmv.sum()-post.refund_amount.sum(),post.net_gmv.sum()],
        ["Band contribution",post.variable_contribution.sum()-nights.fixed_store_cost.sum(),band.contribution.sum()],
        ["City contribution",band.contribution.sum(),cityband.contribution.sum()],
        ["Experiment assigned users",len(users),len(exp)],
    ],columns=["check","expected","actual"])
    check["difference"]=check.actual-check.expected
    check["status"]=np.where(np.isclose(check.actual,check.expected,rtol=0,atol=0.01),"PASS","FAIL")
    assert check.status.eq("PASS").all()
    write(check,"reconciliation")
    return ans,band,citynight,store


def welch(a,b):
    a,b=np.asarray(a,float),np.asarray(b,float)
    diff=a.mean()-b.mean()
    va,vb=a.var(ddof=1)/len(a),b.var(ddof=1)/len(b)
    se=np.sqrt(va+vb)
    if se==0: return diff,diff,diff,1.0 if diff==0 else 0.0
    dof=(va+vb)**2/(va**2/(len(a)-1)+vb**2/(len(b)-1))
    bound=stats.t.ppf(.975,dof)*se
    p=stats.ttest_ind(a,b,equal_var=False).pvalue
    return diff,diff-bound,diff+bound,float(p)


def bootstrap_ratio(t,c,iterations=600):
    """Resample customers, retaining all of each customer's orders."""
    rng=np.random.default_rng(SEED)
    t,c=np.asarray(t,float),np.asarray(c,float)
    observed=t[:,0].sum()/t[:,1].sum()-c[:,0].sum()/c[:,1].sum()
    differences=[]
    for i in range(iterations):
        st=t[rng.integers(0,len(t),len(t))].sum(axis=0)
        sc=c[rng.integers(0,len(c),len(c))].sum(axis=0)
        if st[1] and sc[1]: differences.append(st[0]/st[1]-sc[0]/sc[1])
    lo,hi=np.quantile(differences,[.025,.975])
    # Centered bootstrap null approximation, not an order-level test.
    p=(1+np.sum(np.abs(np.asarray(differences)-observed)>=abs(observed)))/(len(differences)+1)
    return observed,lo,hi,p


def experiment(o,nights,users):
    post=o[o.is_post_launch]
    n=post[post.hour_band.eq("Night")]
    pre=o[~o.is_post_launch]
    daypre=pre[pre.hour_band.eq("Day")].groupby("customer_id",observed=True).size()
    daypost=post[post.hour_band.eq("Day")].groupby("customer_id",observed=True).size()
    p=n.groupby("customer_id",observed=True).agg(night_orders=("order_id","size"),
        night_gmv=("gmv","sum"),night_contribution=("variable_contribution","sum"),delivery_fee=("delivery_fee","sum"))
    u=users.merge(p,left_on="customer_id",right_index=True,how="left")
    fields=["night_orders","night_gmv","night_contribution","delivery_fee"]
    u[fields]=u[fields].fillna(0)
    u["converted"]=u.night_orders.gt(0).astype(int)
    u["pre_day_orders"]=u.customer_id.map(daypre).fillna(0)
    u["post_day_orders"]=u.customer_id.map(daypost).fillna(0)
    u["day_change"]=u.post_day_orders-u.pre_day_orders
    u.to_parquet(DASH/"experiment_users.parquet",index=False)
    t=u[u.experiment_group.eq("free_delivery")]
    c=u[u.experiment_group.eq("control")]
    rows=[]
    def add(metric,cv,tv,result,method):
        d,lo,hi,pv=result
        rows.append(dict(metric=metric,control=cv,treatment=tv,difference=d,
             lift_pct=100*ratio(d,cv),ci_low=lo,ci_high=hi,p_value=pv,method=method))
    cp,tp=c.converted.mean(),t.converted.mean()
    d=tp-cp
    se=np.sqrt(tp*(1-tp)/len(t)+cp*(1-cp)/len(c))
    pooled=(t.converted.sum()+c.converted.sum())/(len(t)+len(c))
    z=d/np.sqrt(pooled*(1-pooled)*(1/len(t)+1/len(c)))
    add("Night conversion (%)",100*cp,100*tp,(100*d,100*(d-1.96*se),100*(d+1.96*se),2*stats.norm.sf(abs(z))),"Two-proportion z-test; unpooled Wald CI (percentage points)")
    add("Night orders / assigned user",c.night_orders.mean(),t.night_orders.mean(),welch(t.night_orders,c.night_orders),"Welch t-test, customer level")
    add("Night AOV (INR)",c.night_gmv.sum()/c.night_orders.sum(),t.night_gmv.sum()/t.night_orders.sum(),
        bootstrap_ratio(t[["night_gmv","night_orders"]],c[["night_gmv","night_orders"]]),"Customer-cluster bootstrap ratio; 600 resamples")
    add("Variable contribution / assigned user (INR)",c.night_contribution.mean(),t.night_contribution.mean(),welch(t.night_contribution,c.night_contribution),"Welch; shared fixed cost excluded")
    add("Post day orders / assigned user",c.post_day_orders.mean(),t.post_day_orders.mean(),welch(t.post_day_orders,c.post_day_orders),"Welch; daytime spillover")
    add("Pre to post day order change / user",c.day_change.mean(),t.day_change.mean(),welch(t.day_change,c.day_change),"Welch; randomized group contrast")
    metrics=write(pd.DataFrame(rows),"experiment_results")
    observed=u.experiment_group.value_counts().reindex(GROUPS).to_numpy()
    sr=stats.chisquare(observed,np.repeat(len(u)/2,2))
    tab=pd.crosstab(u.city,u.experiment_group)
    chi=stats.chi2_contingency(tab)
    pre_result=welch(t.pre_day_orders,c.pre_day_orders)
    checks=write(pd.DataFrame([
        ["Sample ratio mismatch (assumed 50:50)",float(sr.statistic),float(sr.pvalue),"Investigate" if sr.pvalue<.05 else "No evidence of mismatch"],
        ["City assignment balance",float(chi.statistic),float(chi.pvalue),"Investigate" if chi.pvalue<.05 else "No evidence of imbalance"],
        ["Pre-launch day orders / user",pre_result[0],pre_result[3],"Investigate" if pre_result[3]<.05 else "No evidence of imbalance"],
    ],columns=["check","statistic_or_difference","p_value","interpretation"]),"experiment_balance")
    fee=n.assign(free_fee=n.delivery_fee.eq(0)).groupby("experiment_group",observed=True,as_index=False).agg(
        night_orders=("order_id","size"),fee_waived=("free_fee","sum"),average_fee=("delivery_fee","mean"))
    fee["fee_waiver_pct"]=100*fee.fee_waived/fee.night_orders
    write(fee,"experiment_fee_compliance")
    write(u.groupby("experiment_group",as_index=False).agg(assigned_users=("customer_id","size"),ordering_users=("converted","sum"),night_orders=("night_orders","sum"),night_gmv=("night_gmv","sum"),variable_contribution=("night_contribution","sum")),"experiment_group_summary")
    weekly=[]
    for week in range(9,17):
        w=n[n.week_number.eq(week)].groupby("customer_id",observed=True).size()
        ct=c.customer_id.map(w).fillna(0)
        tt=t.customer_id.map(w).fillna(0)
        dd,lo,hi,pv=welch(tt,ct)
        weekly.append([week,ct.mean(),tt.mean(),dd,100*ratio(dd,ct.mean()),lo,hi,pv])
    write(pd.DataFrame(weekly,columns=["week_number","control_orders_per_user","treatment_orders_per_user","difference","lift_pct","ci_low","ci_high","p_value"]),"experiment_weekly")
    return metrics,checks,fee


def behavior(o,nights,users):
    pre=o[~o.is_post_launch & o.hour_band.eq("Day")]
    post=o[o.is_post_launch]
    day=post[post.hour_band.eq("Day")]
    night=post[post.hour_band.eq("Night")]
    u=users.copy()
    for label,frame in [("pre_day",pre),("post_day",day),("post_night",night),("post_total",post)]:
        g=frame.groupby("customer_id",observed=True).agg(**{
            f"{label}_orders":("order_id","size"),f"{label}_gmv":("gmv","sum"),
            f"{label}_net_gmv":("net_gmv","sum"),f"{label}_variable_contribution":("variable_contribution","sum")})
        u=u.merge(g,left_on="customer_id",right_index=True,how="left")
        u[g.columns]=u[g.columns].fillna(0)
    u["segment"]=np.select([u.post_night_orders.gt(0),u.post_day_orders.gt(0)],["Night users","Day-only users"],default="Inactive")
    u["day_change"]=u.post_day_orders-u.pre_day_orders
    u["repeat_night"]=u.post_night_orders.ge(2)
    u["repeat_post"]=u.post_total_orders.ge(2)
    u.to_parquet(DASH/"customer_behavior.parquet",index=False)
    seg=u.groupby("segment",as_index=False).agg(customers=("customer_id","size"),pre_day_orders=("pre_day_orders","sum"),
        post_day_orders=("post_day_orders","sum"),night_orders=("post_night_orders","sum"),
        total_orders=("post_total_orders","sum"),gmv=("post_total_gmv","sum"),
        repeat_customers=("repeat_post","sum"),repeat_night_customers=("repeat_night","sum"))
    seg["orders_per_customer"]=seg.total_orders/seg.customers
    seg["gmv_per_customer"]=seg.gmv/seg.customers
    seg["aov"]=seg.gmv/seg.total_orders.replace(0,np.nan)
    seg["repeat_pct"]=100*seg.repeat_customers/seg.customers
    write(seg,"customer_segments")
    # Descriptive scenario: constant pre-launch daytime demand is a proxy, not a counterfactual.
    active=u[u.segment.eq("Night users")]
    rows=[]
    for city,d in [("All cities",active)]+list(active.groupby("city")):
        pre_count=d.pre_day_orders.sum(); post_count=d.post_day_orders.sum(); n=d.post_night_orders.sum()
        displacement=min(max(pre_count-post_count,0),n)
        day_margin=day.variable_contribution.mean() if city=="All cities" else day.loc[day.city.eq(city),"variable_contribution"].mean()
        fixed=nights.fixed_store_cost.sum() if city=="All cities" else nights.loc[nights.city.eq(city),"fixed_store_cost"].sum()
        night_v=d.post_night_variable_contribution.sum()
        rows.append([city,len(d),pre_count,post_count,n,displacement,n-displacement,100*ratio(displacement,n),night_v,fixed,displacement*day_margin,night_v-fixed-displacement*day_margin])
    cann=write(pd.DataFrame(rows,columns=["city","night_users","pre_day_orders","post_day_orders","night_orders","scenario_displaced_day_orders",
         "scenario_incremental_night_orders","scenario_cannibalization_pct","night_variable_contribution","fixed_cost","scenario_foregone_day_contribution","scenario_incremental_contribution"]),"cannibalization_scenario")
    group=u.groupby("experiment_group",as_index=False).agg(assigned_users=("customer_id","size"),pre_day=("pre_day_orders","sum"),post_day=("post_day_orders","sum"),night_orders=("post_night_orders","sum"))
    group["pre_day_per_user"]=group.pre_day/group.assigned_users
    group["post_day_per_user"]=group.post_day/group.assigned_users
    group["change_per_user"]=group.post_day_per_user-group.pre_day_per_user
    write(group,"daytime_experiment_behavior")
    return seg,cann


def predict(y,h,model):
    y=np.asarray(y,float)
    if model=="Seasonal naive": return np.resize(y[-7:],h)
    if model=="Recent weekday mean":
        return np.array([y[np.arange(len(y))%7==(len(y)+i)%7][-4:].mean() for i in range(h)])
    if model=="Recent mean": return np.repeat(y[-14:].mean(),h)
    # Linear trend plus weekday dummies; fit only on historical data.
    x=np.arange(len(y))
    design=np.column_stack([np.ones(len(y)),x,*[(x%7==k).astype(float) for k in range(1,7)]])
    beta=np.linalg.lstsq(design,y,rcond=None)[0]
    future=np.arange(len(y),len(y)+h)
    xf=np.column_stack([np.ones(h),future,*[(future%7==k).astype(float) for k in range(1,7)]])
    return np.maximum(0,xf@beta)


def forecast(o,nights):
    n=o[o.is_post_launch & o.hour_band.eq("Night")]
    dates=pd.date_range(LAUNCH,END-pd.Timedelta(days=1))
    idx=pd.MultiIndex.from_product([sorted(n.city.astype(str).unique()),dates],names=["city","date"])
    hist=n.groupby(["city","order_date"],observed=True).size()
    hist.index=hist.index.set_names(["city","date"])
    h=hist.reindex(idx,fill_value=0).rename("actual_orders").reset_index()
    write(h,"night_demand_history")
    models=["Seasonal naive","Recent weekday mean","Recent mean","Trend + weekday"]
    back=[]
    for city,g in h.groupby("city"):
        y=g.actual_orders.to_numpy()
        for train in (28,35,42):
            actual=y[train:train+14]
            for m in models:
                p=predict(y[:train],len(actual),m)
                for j,(a,b) in enumerate(zip(actual,p)):
                    back.append([city,m,train,g.date.iloc[train+j],float(a),float(b),float(a-b)])
    back=write(pd.DataFrame(back,columns=["city","model","train_days","date","actual","predicted","error"]),"forecast_model_validation")
    perf=back.groupby(["city","model"],as_index=False).agg(MAE=("error",lambda x:np.abs(x).mean()),RMSE=("error",lambda x:np.sqrt(np.mean(x*x))),abs_error=("error",lambda x:np.abs(x).sum()),actual=("actual","sum"))
    perf["WAPE_pct"]=100*perf.abs_error/perf.actual
    perf["selected"]=False
    perf.loc[perf.groupby("city").MAE.idxmin(),"selected"]=True
    write(perf,"forecast_model_performance")
    future=[]
    costs=nights.groupby("city").fixed_store_cost.sum()/56
    recent=n[n.order_date.ge(END-pd.Timedelta(days=28))]
    margins=recent.groupby("city",observed=True).variable_contribution.mean()
    for city,g in h.groupby("city"):
        model=perf.loc[perf.city.eq(city)&perf.selected,"model"].iloc[0]
        p=predict(g.actual_orders,28,model)
        err=back.loc[back.city.eq(city)&back.model.eq(model),"error"]
        lo,hi=np.quantile(err,[.1,.9])
        for date,val in zip(pd.date_range(END,periods=28),p):
            base=max(0,int(round(val)))
            low=max(0,min(base,int(round(val+lo))))
            high=max(base,int(round(val+hi)))
            future.append([city,date,model,low,base,high,margins.loc[city],costs.loc[city]])
    f=pd.DataFrame(future,columns=["city","date","model","low_orders","base_orders","high_orders","variable_contribution_per_order","daily_fixed_cost"])
    for scenario in ["low","base","high"]:
        f[scenario+"_contribution"]=f[scenario+"_orders"]*f.variable_contribution_per_order-f.daily_fixed_cost
    write(f,"night_demand_forecast")
    s=f.groupby("city",as_index=False).agg(low_orders=("low_orders","sum"),base_orders=("base_orders","sum"),high_orders=("high_orders","sum"),
        low_contribution=("low_contribution","sum"),base_contribution=("base_contribution","sum"),high_contribution=("high_contribution","sum"),fixed_cost=("daily_fixed_cost","sum"))
    write(s,"forecast_profitability_projection")
    return f,s,perf


def main():
    o,nights,users,cost=prepare()
    answers,band,city,store=business(o,nights,users)
    exp,checks,fee=experiment(o,nights,users)
    seg,cann=behavior(o,nights,users)
    f,projection,perf=forecast(o,nights)
    print(answers.to_string(index=False))
    print("\nExperiment:\n",exp.to_string(index=False))
    print("\nForecast:\n",projection.to_string(index=False))
    print("\nAll reconciliation tests passed; outputs and dashboard data generated.")

if __name__=="__main__":
    main()

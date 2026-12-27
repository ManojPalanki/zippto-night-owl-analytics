"""Zippto Night Owl decision dashboard. Run: streamlit run dashboard/app.py"""
from pathlib import Path
import numpy as np
import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
import streamlit as st
from scipy import stats

ROOT=Path(__file__).resolve().parents[1]
DATA=ROOT/"dashboard/data"
OUT=ROOT/"outputs"
PAGES=["Executive Overview","Profitability & Unit Economics","A/B Experiment","Customer Behavior","Demand Forecast"]
COLORS={"Day":"#5CB5C1","Night":"#6D5CE7","control":"#597C8B","free_delivery":"#7960DF"}
st.set_page_config(page_title="Zippto | Night Owl",page_icon="🌙",layout="wide",initial_sidebar_state="expanded")
st.markdown("""<style>
.block-container{padding-top:2rem;padding-bottom:2rem;max-width:1460px}
[data-testid="stMetric"]{background:#f5f7fb;border:1px solid #e3e7ef;border-radius:11px;padding:13px 15px}
[data-testid="stMetricLabel"]{color:#43536a}
[data-testid="stMetricValue"]{font-weight:650;color:#18233b}
h1,h2,h3{letter-spacing:-.035em}
</style>""",unsafe_allow_html=True)

@st.cache_resource(show_spinner=False)
def datasets():
    # Shared read-only frames, not copied on each rerun.
    return (pd.read_parquet(DATA/"orders.parquet"),pd.read_parquet(DATA/"store_nights.parquet"),
            pd.read_parquet(DATA/"assigned_users.parquet"),pd.read_parquet(DATA/"customer_behavior.parquet"))

@st.cache_data(show_spinner=False)
def table(name):
    return pd.read_csv(OUT/f"{name}.csv")

def amount(x):
    return "—" if not np.isfinite(x) else f"₹{x:,.2f}"

def number(x):
    return "—" if not np.isfinite(x) else f"{x:,.0f}"

def pc(x):
    return "—" if not np.isfinite(x) else f"{x:.2f}%"

def div(a,b):
    return a/b if b else np.nan

def metrics(frame, fixed_cost):
    n=len(frame)
    rep=frame.groupby("customer_id",observed=True).size()
    return dict(orders=n,gmv=frame.gmv.sum(),net_gmv=frame.net_gmv.sum(),
       aov=div(frame.gmv.sum(),n),contribution=frame.variable_contribution.sum()-fixed_cost,
       cm_order=div(frame.variable_contribution.sum()-fixed_cost,n),
       ontime=100*div(frame.on_time.sum(),n),repeat=100*div(rep.ge(2).sum(),len(rep)),
       refund=100*div(frame.refund_amount.sum(),frame.gmv.sum()))

def plot(fig):
    fig.update_layout(template="plotly_white",margin=dict(t=18,l=20,r=20,b=18),
        font=dict(color="#27344c",size=12),legend=dict(orientation="h",y=1.12),
        hoverlabel=dict(bgcolor="white"))
    st.plotly_chart(fig,width="stretch",config={"displayModeBar":False})

def export(frame,name):
    st.download_button("Download table",frame.to_csv(index=False).encode(),f"{name}.csv","text/csv",key="download_"+name)

if not all((DATA/x).exists() for x in ["orders.parquet","store_nights.parquet","assigned_users.parquet","customer_behavior.parquet"]):
    st.error("Dashboard datasets are missing. Run python src/clean_data.py and python src/analyze.py from the repository root.")
    st.stop()

orders,nights,users,cohorts=datasets()
all_cities=sorted(orders.city.astype(str).unique())
st.sidebar.markdown("## ZIP PTO / NIGHT OWL".replace("ZIP PTO","ZIPPTO"))
page=st.sidebar.radio("Explore",PAGES,label_visibility="collapsed")
st.sidebar.divider()
city=st.sidebar.multiselect("City",all_cities,default=all_cities)
st.sidebar.caption("Source: India AI Open challenge dataset · 2026")
if not city:
    st.warning("Select at least one city.")
    st.stop()

# Forecast has its own future time horizon; historical filters would be misleading here.
if page=="Demand Forecast":
    st.title("Demand forecast")
    st.caption("Four-week night demand outlook · 23 November – 20 December 2026")
    horizon=st.sidebar.slider("Forecast horizon (days)",7,28,28,7)
    scenario=st.sidebar.radio("Scenario",["Low","Base","High"],index=1)
    f=table("night_demand_forecast")
    f["date"]=pd.to_datetime(f.date)
    f=f[f.city.isin(city)&f.date.lt(f.date.min()+pd.Timedelta(days=horizon))]
    hist=table("night_demand_history")
    hist["date"]=pd.to_datetime(hist.date)
    hist=hist[hist.city.isin(city)].groupby("date",as_index=False).actual_orders.sum()
    pred=f.groupby("date",as_index=False)[["low_orders","base_orders","high_orders"]].sum()
    scenario_key=scenario.lower()
    c=st.columns(3)
    c[0].metric("Forecast orders",number(f[scenario_key+"_orders"].sum()))
    c[1].metric("Contribution",amount(f[scenario_key+"_contribution"].sum()))
    c[2].metric("Fixed operating costs",amount(f.daily_fixed_cost.sum()))
    st.subheader("Daily demand and planning range")
    fig=go.Figure()
    fig.add_scatter(x=hist.date,y=hist.actual_orders,name="Actual",line=dict(color="#52617e",width=2))
    fig.add_scatter(x=pred.date,y=pred.low_orders,name="Low",line=dict(width=0),showlegend=False)
    fig.add_scatter(x=pred.date,y=pred.high_orders,name="Planning range",fill="tonexty",fillcolor="rgba(109,92,231,0.18)",line=dict(width=0))
    fig.add_scatter(x=pred.date,y=pred.base_orders,name="Base forecast",line=dict(color="#6D5CE7",width=3))
    fig.update_yaxes(title_text="Night orders")
    plot(fig)
    st.caption("Range uses empirical backtest residual quantiles, not a calibrated probability interval. Future unit contribution and nightly costs are held constant.")
    st.subheader("Projected profitability by city")
    summary=f.groupby("city",as_index=False)[["low_orders","base_orders","high_orders","low_contribution","base_contribution","high_contribution"]].sum()
    st.dataframe(summary,width="stretch",hide_index=True)
    export(summary,"forecast_scenarios")
    with st.expander("Model selection and walk-forward validation"):
        p=table("forecast_model_performance")
        st.dataframe(p[p.city.isin(city)].drop(columns=["abs_error","actual"]),hide_index=True,width="stretch")
    st.stop()

weeks=st.sidebar.slider("Weeks",1,16,(9,16))
bands=st.sidebar.multiselect("Hour band",["Day","Night"],default=["Day","Night"])
groups=st.sidebar.multiselect("Experiment group",["control","free_delivery"],default=["control","free_delivery"])
all_stores=sorted(orders.loc[orders.city.isin(city),"store_id"].astype(str).unique())
selected_stores=all_stores
if page in ["Executive Overview","Profitability & Unit Economics"]:
    selected_stores=st.sidebar.multiselect("Store drill-down",all_stores,default=all_stores)
if not bands or not groups or not selected_stores:
    st.warning("Select at least one value in every filter.")
    st.stop()
shared_fixed=len(groups)==2
mask=(orders.city.isin(city)&orders.week_number.between(*weeks)&orders.hour_band.isin(bands)&
      orders.experiment_group.isin(groups)&orders.store_id.isin(selected_stores))
# Select only the columns used by the dashboard; no full-dataframe copy.
view=orders.loc[mask,["order_id","customer_id","store_id","city","order_date","hour","hour_band","week_number",
     "experiment_group","gmv","net_gmv","refund_amount","net_revenue","variable_contribution","total_variable_cost","on_time"]]
schedule=nights.loc[nights.city.isin(city)&nights.week_number.between(*weeks)&
    nights.store_id.isin(selected_stores)&nights.hour_band.isin(bands)]
fixed=float(schedule.fixed_store_cost.sum()) if shared_fixed else 0.0
scope="Contribution" if shared_fixed else "Variable contribution"
if not shared_fixed:
    st.info("One experiment group selected: shared night store costs are not allocated to treatment/control. Contribution metrics shown are variable-only.")

if page=="Executive Overview":
    st.title("Night delivery performance")
    st.caption("Delivered orders · selected cities, weeks, bands, groups and stores")
    m=metrics(view,fixed)
    a=st.columns(4)
    a[0].metric("Delivered orders",number(m["orders"]))
    a[1].metric("Net GMV",amount(m["net_gmv"]))
    a[2].metric("Average order value",amount(m["aov"]))
    a[3].metric(scope+" / order",amount(m["cm_order"]))
    b=st.columns(4)
    b[0].metric("On-time delivery",pc(m["ontime"]))
    b[1].metric("Repeat customer rate",pc(m["repeat"]))
    b[2].metric("Refund rate",pc(m["refund"]))
    b[3].metric(scope,amount(m["contribution"]))
    st.caption("Repeat rate = customers with at least two selected delivered orders / customers with at least one. Select Night and weeks 9–16 for the business-question definition.")
    l,r=st.columns([1.55,1])
    with l:
        st.subheader("Daily order demand")
        trend=view.groupby(["order_date","hour_band"],observed=True).size().rename("orders").reset_index()
        plot(px.line(trend,x="order_date",y="orders",color="hour_band",color_discrete_map=COLORS,labels={"order_date":"Date","hour_band":"Period"}))
    with r:
        st.subheader("Net GMV by city")
        g=view.groupby("city",observed=True,as_index=False).net_gmv.sum().sort_values("net_gmv")
        plot(px.bar(g,x="net_gmv",y="city",orientation="h",color_discrete_sequence=["#5CB5C1"],labels={"net_gmv":"Net GMV (INR)","city":""}))
    st.subheader("Period and city drill-down")
    g=view.groupby(["city","hour_band"],observed=True,as_index=False).agg(orders=("order_id","size"),gmv=("gmv","sum"),net_gmv=("net_gmv","sum"),variable_contribution=("variable_contribution","sum"),on_time_orders=("on_time","sum"))
    if shared_fixed:
        f=schedule.groupby(["city","hour_band"],as_index=False).fixed_store_cost.sum()
        g=g.merge(f,on=["city","hour_band"],how="outer").fillna(0)
    else:g["fixed_store_cost"]=0.0
    g["contribution"]=g.variable_contribution-g.fixed_store_cost
    g["margin_per_order"]=g.contribution/g.orders.replace(0,np.nan)
    g["aov"]=g.gmv/g.orders.replace(0,np.nan)
    g["on_time_pct"]=100*g.on_time_orders/g.orders.replace(0,np.nan)
    st.dataframe(g,hide_index=True,width="stretch")
    export(g,"executive_summary")

elif page=="Profitability & Unit Economics":
    st.title("Profitability & unit economics")
    st.caption("Contribution = goods margin + delivery fee − rider − packaging − applicable fixed night costs")
    a=st.columns(4)
    a[0].metric("Net revenue",amount(view.net_revenue.sum()))
    a[1].metric("Variable cost",amount(view.total_variable_cost.sum()))
    a[2].metric("Shared fixed cost" if shared_fixed else "Fixed cost allocated",amount(fixed))
    a[3].metric(scope,amount(view.variable_contribution.sum()-fixed))
    g=view.groupby(["city","hour_band"],observed=True,as_index=False).agg(orders=("order_id","size"),variable_contribution=("variable_contribution","sum"))
    if shared_fixed:
        g=g.merge(schedule.groupby(["city","hour_band"],as_index=False).fixed_store_cost.sum(),on=["city","hour_band"],how="outer").fillna(0)
    else:g["fixed_store_cost"]=0.0
    g["contribution"]=g.variable_contribution-g.fixed_store_cost
    g["contribution_per_order"]=g.contribution/g.orders.replace(0,np.nan)
    st.subheader("Contribution per order by city and time band")
    plot(px.bar(g,x="city",y="contribution_per_order",color="hour_band",barmode="group",color_discrete_map=COLORS,labels={"contribution_per_order":"INR / order","hour_band":"Period"}))
    l,r=st.columns(2)
    with l:
        st.subheader("Hourly variable contribution")
        h=view.groupby("hour",as_index=False).agg(orders=("order_id","size"),contribution=("variable_contribution","sum"))
        h["per_order"]=h.contribution/h.orders.replace(0,np.nan)
        plot(px.bar(h,x="hour",y="per_order",color_discrete_sequence=["#6D5CE7"],labels={"per_order":"Variable INR / order","hour":"Hour (IST)"}))
        st.caption("Fixed costs are per store-night, not per hour.")
    with r:
        st.subheader("Store contribution")
        s=view.groupby(["city","store_id"],observed=True,as_index=False).agg(orders=("order_id","size"),variable_contribution=("variable_contribution","sum"))
        if shared_fixed:
            s=s.merge(schedule.groupby(["city","store_id"],as_index=False).fixed_store_cost.sum(),on=["city","store_id"],how="outer").fillna(0)
        else:s["fixed_store_cost"]=0
        s["contribution"]=s.variable_contribution-s.fixed_store_cost
        s=s.sort_values("contribution")
        plot(px.bar(s,x="contribution",y="store_id",orientation="h",color="contribution",color_continuous_scale=["#D35B6B","#E9E9EF","#5CB5C1"],color_continuous_midpoint=0,labels={"store_id":"","contribution":"INR"}))
    st.subheader("Store drill-down")
    st.dataframe(s,hide_index=True,width="stretch")
    export(s,"store_profitability")
    if shared_fixed:
        st.caption(f"{len(schedule):,} operating store-nights; {int(schedule.night_orders.eq(0).sum()):,} nights with zero orders. All selected operating nights are charged.")

elif page=="A/B Experiment":
    st.title("A/B experiment")
    st.caption("Intent-to-treat: assigned users remain in the denominator even if they placed zero orders.")
    population=users.loc[users.city.isin(city)&users.experiment_group.isin(groups),["customer_id","experiment_group"]]
    u=view.groupby("customer_id",observed=True).agg(orders=("order_id","size"),gmv=("gmv","sum"),contribution=("variable_contribution","sum"))
    pop=population.merge(u,left_on="customer_id",right_index=True,how="left").fillna({"orders":0,"gmv":0,"contribution":0})
    pop["converted"]=pop.orders.gt(0)
    g=pop.groupby("experiment_group",as_index=False).agg(assigned_users=("customer_id","size"),ordering_users=("converted","sum"),
        total_orders=("orders","sum"),gmv=("gmv","sum"),variable_contribution=("contribution","sum"))
    g["orders_per_user"]=g.total_orders/g.assigned_users
    g["conversion_pct"]=100*g.ordering_users/g.assigned_users
    g["variable_margin_per_user"]=g.variable_contribution/g.assigned_users
    st.dataframe(g,hide_index=True,width="stretch")
    l,r=st.columns(2)
    with l:
        st.subheader("Orders per assigned user")
        plot(px.bar(g,x="experiment_group",y="orders_per_user",color="experiment_group",color_discrete_map=COLORS))
    with r:
        st.subheader("Variable contribution per assigned user")
        plot(px.bar(g,x="experiment_group",y="variable_margin_per_user",color="experiment_group",color_discrete_map=COLORS))
    if len(g)==2:
        t=pop[pop.experiment_group.eq("free_delivery")].orders
        c=pop[pop.experiment_group.eq("control")].orders
        lift=100*div(t.mean()-c.mean(),c.mean())
        st.metric("Selected-scope order lift",pc(lift))
        result=stats.ttest_ind(t,c,equal_var=False)
        st.caption(f"Customer-level Welch p-value: {result.pvalue:.3g}. Confirmatory inference is the pre-specified full post-launch night window; filtered tests are exploratory.")
    else:st.caption("Select both experiment groups to calculate a contrast.")
    st.subheader("Weekly orders per assigned user")
    w=view.groupby(["week_number","experiment_group"],observed=True).size().rename("orders").reset_index()
    den=population.groupby("experiment_group").size().rename("assigned_users")
    full=pd.MultiIndex.from_product([range(weeks[0],weeks[1]+1),groups],names=["week_number","experiment_group"]).to_frame(index=False)
    w=full.merge(w,on=["week_number","experiment_group"],how="left").fillna({"orders":0}).merge(den,left_on="experiment_group",right_index=True)
    w["orders_per_user"]=w.orders/w.assigned_users
    plot(px.line(w,x="week_number",y="orders_per_user",color="experiment_group",color_discrete_map=COLORS,markers=True))
    export(g,"experiment_selected_scope")
    with st.expander("Full 8-week post-launch night experiment · fixed benchmark, not filtered"):
        st.dataframe(table("experiment_results"),hide_index=True,width="stretch")
        st.dataframe(table("experiment_balance"),hide_index=True,width="stretch")
        st.dataframe(table("experiment_fee_compliance"),hide_index=True,width="stretch")

else:
    st.title("Customer behavior")
    st.caption("Night/day-only/inactive segments are defined using the full post-launch period; activity and spending use your selected filters.")
    base=cohorts.loc[cohorts.city.isin(city)&cohorts.experiment_group.isin(groups),["customer_id","segment","experiment_group"]]
    selected=view.groupby("customer_id",observed=True).agg(orders=("order_id","size"),gmv=("gmv","sum"))
    pop=base.merge(selected,left_on="customer_id",right_index=True,how="left").fillna({"orders":0,"gmv":0})
    pop["repeat"]=pop.orders.ge(2)
    g=pop.groupby("segment",as_index=False).agg(customers=("customer_id","size"),orders=("orders","sum"),gmv=("gmv","sum"),repeat_customers=("repeat","sum"))
    g["orders_per_customer"]=g.orders/g.customers
    g["spend_per_customer"]=g.gmv/g.customers
    g["repeat_rate"]=100*g.repeat_customers/g.customers
    l,r=st.columns(2)
    with l:
        st.subheader("Customer segments")
        plot(px.bar(g,x="segment",y="customers",color_discrete_sequence=["#6D5CE7"]))
    with r:
        st.subheader("Selected-period spending per customer")
        plot(px.bar(g,x="segment",y="spend_per_customer",color_discrete_sequence=["#5CB5C1"]))
    st.dataframe(g,hide_index=True,width="stretch")
    export(g,"customer_behavior")
    st.subheader("Selected-period day and night order volumes")
    w=view.groupby(["week_number","hour_band"],observed=True).size().rename("orders").reset_index()
    plot(px.bar(w,x="week_number",y="orders",color="hour_band",barmode="group",color_discrete_map=COLORS))
    if shared_fixed:
        with st.expander("Full pre/post cannibalization scenario · selected cities, both groups"):
            can=table("cannibalization_scenario")
            st.dataframe(can[can.city.isin(city)],hide_index=True,width="stretch")
            st.caption("Constant pre-launch daytime demand is only a planning proxy. These estimates do not establish causal cannibalization.")

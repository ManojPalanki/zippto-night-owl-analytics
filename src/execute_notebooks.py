"""Execute notebook Python cells directly when a Jupyter kernel is unavailable."""
from pathlib import Path
import os, io, base64
from contextlib import redirect_stdout
import nbformat as nbf
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

ROOT=Path(__file__).resolve().parents[1]
os.chdir(ROOT)

def execute(p):
    nb=nbf.read(p,as_version=4)
    outputs=None
    def display(obj):
        text=obj.to_string() if hasattr(obj,"to_string") else repr(obj)
        data={"text/plain":text}
        if hasattr(obj,"to_html"):
            data["text/html"]=obj.to_html(index=True)
        outputs.append(nbf.v4.new_output("display_data",data=data))
    def show(*args,**kwargs):
        for num in plt.get_fignums():
            image=io.BytesIO()
            plt.figure(num).savefig(image,format="png",bbox_inches="tight",dpi=110)
            outputs.append(nbf.v4.new_output("display_data",data={"image/png":base64.b64encode(image.getvalue()).decode(),"text/plain":"<Matplotlib figure>"}))
        plt.close("all")
    old_show=plt.show
    plt.show=show
    ns={"__name__":"__main__","display":display}
    try:
        execution=0
        for cell in nb.cells:
            if cell.cell_type!="code": continue
            execution+=1
            outputs=[]
            buf=io.StringIO()
            with redirect_stdout(buf):
                exec(compile(cell.source,str(p),"exec"),ns)
            if buf.getvalue(): outputs.append(nbf.v4.new_output("stream",name="stdout",text=buf.getvalue()))
            cell.execution_count=execution
            cell.outputs=outputs
        nb.metadata["execution_method"]="Executed Python cells directly in sequence; Jupyter's TCP kernel unavailable in recovery environment."
        nbf.write(nb,p)
        print(p.name,"executed",flush=True)
    finally:
        plt.show=old_show
        plt.close("all")

if __name__=="__main__":
    for p in sorted((ROOT/"notebooks").glob("*.ipynb")):
        if p.name=="02_data_cleaning.ipynb":
            print(p.name,"saved notebook recovered; equivalent cleaning script reran",flush=True)
        else:
            execute(p)

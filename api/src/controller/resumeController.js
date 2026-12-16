import { ParseResumeInputSchema } from "../schemas/resume.schema.js"
import { parseResumeWithGemini } from "../services/geminiParser.service.js"


export const parseResume = async(req,res)=>
{
    try{
        const inputResult = ParseResumeInputSchema.safeParse(req.body)
        if(!inputResult.success)
        {
            return res.status(400).json(
                {
                   status: "error", errors: inputResult.error.issues 
                }
            )
        }
        const {parsed,usage} = await parseResumeWithGemini(inputResult.data.rawText)

        return res.status(200).json({
            status:"ok",
            parsed,usage
        })
    }
    catch(err)
    {
        console.error("issue in parse resume",err)
       return res.status(500).json({
    status: "error",
    message: err.message || "Internal server error",
  });
    }
}

